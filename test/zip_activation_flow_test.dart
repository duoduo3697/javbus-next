import 'dart:async';
import 'dart:io';

import 'package:jnext/features/guest/guest_app.dart';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/main.dart' as entry;
import 'package:jnext/shared/widgets/launch_mark.dart';
import 'package:jnext/features/activation/zip_activation_app.dart';
import 'package:jnext/features/activation/activation_code.dart';

class NetworkProbe extends HttpOverrides {
  int requests = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    requests++;
    return super.createHttpClient(context);
  }
}

Future<NetworkProbe> prepareStartup(WidgetTester tester) async {
  // runApp's warm-up frame can otherwise reuse the previous test's timestamp.
  await tester.pumpWidget(const SizedBox.shrink());
  final previous = HttpOverrides.current;
  final network = NetworkProbe();
  HttpOverrides.global = network;
  addTearDown(() => HttpOverrides.global = previous);
  return network;
}

Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (ready()) {
      await tester.pumpAndSettle();
      return;
    }
  }
  fail('Async operation did not complete');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.jnext/actions');
  late Directory root;
  late SharedPreferences prefs;
  late Completer<void> activated;
  int exports = 0, folders = 0, launchSignals = 0;
  bool cancelFolder = false, failExport = false, cancelPick = false;
  final activationCode = Platform.environment['JNEXT_ACTIVATION_TEST_CODE'];
  void source({bool encrypted = true}) {
    final archive = Archive()
      ..add(ArchiveFile.string('hello.txt', 'real file content'));
    File('${root.path}/source.zip').writeAsBytesSync(
      ZipEncoder(password: encrypted ? 'file-password' : null)
          .encodeBytes(archive),
    );
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('zip-ui-test-');
    SharedPreferences.setMockInitialValues({
      'theme': 'dark',
      'mainEntry': '/favorites',
      'history': 'preserved',
    });
    prefs = await SharedPreferences.getInstance();
    activated = Completer<void>();
    launchSignals = 0;
    exports = 0;
    folders = 0;
    cancelFolder = false;
    failExport = false;
    cancelPick = false;
    source();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'zipDirectory':
              return root.path;
            case 'pickZipFolder':
              folders++;
              return cancelFolder ? null : 'content://test/folder';
            case 'pickZip':
              if (cancelPick) return null;
              File('${root.path}/source.zip')
                  .copySync('${root.path}/input.zip');
              return {'path': '${root.path}/input.zip', 'name': 'files.zip'};
            case 'exportZip':
              exports++;
              if (failExport) throw PlatformException(code: 'export_failed');
              expect(
                File('${(call.arguments as Map)['path']}/hello.txt')
                    .readAsStringSync(),
                'real file content',
              );
              return 'files';
            case 'launchReady':
              launchSignals++;
              return null;
            case 'syncTheme':
              return null;
            case 'systemInfo':
              return {'version': 'test', 'system': 'Android', 'device': 'test'};
            default:
              throw PlatformException(code: 'unexpected_call');
          }
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    root.deleteSync(recursive: true);
  });
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ZipActivationApp(
        preferences: prefs,
        onActivated: () async {
          activated.complete();
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester) =>
      tester.tap(find.bySemanticsLabel('选择 ZIP 文件'));
  Future<void> password(WidgetTester tester, String value) async {
    await select(tester);
    await waitFor(tester, () => find.text('输入解压密码').evaluate().isNotEmpty);
    await tester.enterText(find.byType(EditableText), value);
    await tester.tap(find.text('解压'));
  }

  testWidgets(
    'production entry gates routes with no session I/O or HTTP clients',
    (tester) async {
      var secureCalls = 0;
      final network = await prepareStartup(tester);
      HttpClient().close(force: true);
      expect(network.requests, 1);
      network.requests = 0;
      const secure = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secure, (_) async {
            secureCalls++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(secure, null),
      );
      await entry.startJNext(initialLocation: '/me/account');
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('选择 ZIP 文件'), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      expect(find.text('片源库'), findsNothing);
      expect(find.text('解压工具'), findsNothing);
      expect(secureCalls, 0);
      expect(network.requests, 0);
      expect(prefs.getString('history'), 'preserved');
    },
  );
  testWidgets(
    'persisted activation skips the gate and overlaps independent session reads without waiting for the supplement',
    (tester) async {
      final network = await prepareStartup(tester);
      await prefs.setBool(zipActivationKey, true);
      const secure = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final mainRead = Completer<String?>(),
          supplementRead = Completer<String?>();
      final reads = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(secure, (call) async {
        final key = (call.arguments as Map)['key'] as String;
        reads.add(key);
        return key == 'javbus.session.v1'
            ? mainRead.future
            : supplementRead.future;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(secure, null));

      final startup = entry.startJNext(initialLocation: '/me/about');
      await tester.pump();
      final startedTogether = [...reads];
      expect(find.byType(MaterialApp), findsNothing);
      expect(launchSignals, 0);
      expect(network.requests, 0);
      expect(find.byType(GuestApp), findsNothing);
      mainRead.complete(null);
      await tester.pump();
      expect(find.byType(GuestApp), findsOneWidget);
      expect(find.byType(LaunchMark), findsNothing);
      expect(launchSignals, 1);
      supplementRead.complete(null);
      await startup;
      // The guest catalog can keep animating independently of launch.
      await tester.pump(const Duration(milliseconds: 16));
      expect(launchSignals, 1);
      expect(
        startedTogether,
        unorderedEquals(['javbus.session.v1', 'javdb.session.v1']),
      );
      expect(reads, startedTogether);
      expect(find.bySemanticsLabel('选择 ZIP 文件'), findsNothing);
      expect(find.byType(GuestApp), findsOneWidget);
      expect(find.text('片源库'), findsNothing);
      expect(network.requests, 0);
      expect(prefs.getString('history'), 'preserved');
    },
  );
  testWidgets(
    'a main storage failure opens the guest catalog without a login check',
    (tester) async {
      final network = await prepareStartup(tester);
      await prefs.setBool(zipActivationKey, true);
      const secure = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(secure, (call) async {
        if ((call.arguments as Map)['key'] == 'javbus.session.v1') {
          throw PlatformException(code: 'unavailable');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(secure, null));
      await entry.startJNext();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(launchSignals, 1);
      expect(find.byType(GuestApp), findsOneWidget);
      expect(find.byType(LaunchMark), findsNothing);
      expect(network.requests, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cancelled file selection stays idle', (tester) async {
    cancelPick = true;
    await open(tester);
    await select(tester);
    await tester.pumpAndSettle();
    expect(find.text('仅支持 ZIP · 最大 32 MB'), findsOneWidget);
    expect(folders, 0);
    expect(exports, 0);
    expect(prefs.getBool(zipActivationKey), isNull);
  });
  testWidgets(
    'wrong password retains input; archive password really extracts without activation',
    (tester) async {
      await open(tester);
      await password(tester, 'wrong');
      await waitFor(tester, () => find.text('密码错误，请重试').evaluate().isNotEmpty);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'wrong',
      );
      expect(exports, 0);
      await tester.enterText(find.byType(EditableText), 'file-password');
      await tester.tap(find.text('解压'));
      await waitFor(
        tester,
        () => find.textContaining('已解压到').evaluate().isNotEmpty,
      );
      expect(exports, 1);
      expect(prefs.getBool(zipActivationKey), isNull);
      expect(activated.isCompleted, isFalse);
    },
  );
  testWidgets(
    'entry code activates without decrypting the selected ZIP or asking for output',
    (tester) async {
      await open(tester);
      await password(tester, activationCode!);
      await waitFor(tester, () => activated.isCompleted);
      expect(exports, 0);
      expect(folders, 0);
      expect(prefs.getBool(zipActivationKey), isTrue);
      expect(prefs.getString('theme'), 'dark');
      expect(prefs.getString('history'), 'preserved');
    },
    skip: activationCode == null,
  );
  testWidgets(
    'unencrypted ZIP extracts immediately without a password prompt',
    (tester) async {
      source(encrypted: false);
      await open(tester);
      await select(tester);
      await waitFor(
        tester,
        () => find.textContaining('已解压到').evaluate().isNotEmpty,
      );
      expect(find.text('输入解压密码'), findsNothing);
      expect(exports, 1);
      expect(prefs.getBool(zipActivationKey), isNull);
    },
  );
  testWidgets('cancelled export and failed export never activate', (
    tester,
  ) async {
    cancelFolder = true;
    await open(tester);
    await password(tester, 'file-password');
    await waitFor(tester, () => find.text('正在处理…').evaluate().isEmpty);
    expect(exports, 0);
    expect(prefs.getBool(zipActivationKey), isNull);
    cancelFolder = false;
    failExport = true;
    await password(tester, 'file-password');
    await waitFor(
      tester,
      () => find.textContaining('无法读取或保存文件').evaluate().isNotEmpty,
    );
    expect(prefs.getBool(zipActivationKey), isNull);
  });
  for (final size in [
    const Size(360, 640),
    const Size(892, 412),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'centered ZIP target and password fit $size dark=$dark with keyboard/large text',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          tester.platformDispatcher.textScaleFactorTestValue = 1.6;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await prefs.setString('theme', dark ? 'dark' : 'light');
          await open(tester);
          final box = tester.getRect(find.bySemanticsLabel('选择 ZIP 文件'));
          expect((box.center.dy - size.height / 2).abs(), lessThan(1));
          expect((box.center.dx - size.width / 2).abs(), lessThan(1));
          await select(tester);
          await waitFor(
            tester,
            () => find.text('输入解压密码').evaluate().isNotEmpty,
          );
          if (size.width > size.height) {
            tester.view.viewInsets = const FakeViewPadding(bottom: 230);
            addTearDown(tester.view.resetViewInsets);
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.text('取消'));
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          expect(prefs.getBool(zipActivationKey), isNull);
        },
      );
    }
  }
}
