import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/features/local_media/shizuku_directory_page.dart';

class ShizukuFixture extends LocalMediaPlatform {
  bool authorized = true, denied = false, failMore = false;
  int requests = 0;
  final calls = <({String path, int offset})>[];
  @override
  Future<({bool running, bool authorized, String storage})>
  shizukuStatus() async =>
      (running: true, authorized: authorized, storage: '/storage/emulated/0');
  @override
  Future<void> requestShizuku() async {
    requests++;
    if (denied) {
      throw PlatformException(code: 'denied', message: '未获得 Shizuku 授权');
    }
    authorized = true;
  }

  @override
  Future<({List<({String name, String path})> folders, int? next})>
  shizukuFolders(String path, {int offset = 0}) async {
    calls.add((path: path, offset: offset));
    if (offset > 0 && failMore) {
      throw PlatformException(code: 'offline', message: '服务已断开，原有记录保留');
    }
    if (path.endsWith('/ThunderDownload')) {
      return (folders: <({String name, String path})>[], next: null);
    }
    return (
      folders: [
        if (offset == 0)
          (name: '虚构下载目录名称很长时完整换行显示.test', path: '$path/test.app'),
        if (offset > 0) (name: '另一个目录', path: '$path/other.app'),
      ],
      next: offset == 0 ? 64 : null,
    );
  }

  @override
  Future<MediaDirectory> authorizeShizukuDirectory(String path) async =>
      MediaDirectory('shizuku:$path', 'ThunderDownload');
}

Widget app(ShizukuFixture platform, {bool dark = false, Widget? home}) {
  final theme = dark ? AppTheme.dark : AppTheme.light;
  return ProviderScope(
    overrides: [localMediaPlatformProvider.overrideWithValue(platform)],
    child: MaterialApp(
      theme: AppTheme.material(theme),
      builder: (_, child) => FTheme(data: theme, child: child!),
      home: home ?? const ShizukuDirectoryPage(),
    ),
  );
}

void main() {
  testWidgets('pull rechecks connection and reloads the current directory', (
    tester,
  ) async {
    final platform = ShizukuFixture();
    await tester.pumpWidget(app(platform));
    await tester.pumpAndSettle();
    expect(find.byTooltip('重新检查连接'), findsNothing);
    expect(platform.calls.length, 1);
    await tester.drag(find.byType(ListView), const Offset(0, 420));
    await tester.pumpAndSettle();
    expect(platform.calls.length, 2);
    expect(platform.calls.last.path, platform.calls.first.path);
    expect(platform.calls.last.offset, 0);
  });
  testWidgets(
    'denied permission can be retried and broad roots cannot be selected',
    (tester) async {
      final platform = ShizukuFixture()
        ..authorized = false
        ..denied = true;
      await tester.pumpWidget(app(platform));
      await tester.pumpAndSettle();
      expect(platform.calls, isEmpty);
      await tester.tap(find.text('连接并授权'));
      await tester.pumpAndSettle();
      expect(find.text('未获得 Shizuku 授权'), findsOneWidget);
      platform.denied = false;
      await tester.tap(find.text('连接并授权'));
      await tester.pumpAndSettle();
      expect(platform.requests, 2);
      expect(platform.calls.single.path, '/storage/emulated/0/Android/data');
      await tester.scrollUntilVisible(find.text('使用此目录'), 200);
      await tester.pumpAndSettle();
      final button = tester.widget<FButton>(
        find
            .ancestor(of: find.text('使用此目录'), matching: find.byType(FButton))
            .first,
      );
      expect(button.onPress, isNull);
    },
  );
  testWidgets(
    'directory pagination preserves existing entries on failure and retries the same cursor',
    (tester) async {
      final platform = ShizukuFixture()..failMore = true;
      await tester.pumpWidget(app(platform));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('加载更多目录'));
      await tester.tap(find.text('加载更多目录'));
      await tester.pumpAndSettle();
      expect(find.text('服务已断开，原有记录保留'), findsOneWidget);
      expect(find.text('虚构下载目录名称很长时完整换行显示.test'), findsOneWidget);
      platform.failMore = false;
      await tester.ensureVisible(find.text('加载更多目录'));
      await tester.tap(find.text('加载更多目录'));
      await tester.pumpAndSettle();
      expect(platform.calls.map((c) => c.offset), [0, 64, 64]);
      expect(find.text('另一个目录'), findsOneWidget);
    },
  );
  testWidgets(
    'selecting the Thunder shortcut returns a persisted enhanced root',
    (tester) async {
      MediaDirectory? picked;
      final platform = ShizukuFixture();
      await tester.pumpWidget(
        app(
          platform,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await Navigator.of(context).push<MediaDirectory>(
                  MaterialPageRoute(
                    builder: (_) => const ShizukuDirectoryPage(),
                  ),
                );
              },
              child: const Text('选择目录'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('选择目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('前往迅雷下载目录'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('使用此目录'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('使用此目录'));
      await tester.pumpAndSettle();
      expect(picked!.usesShizuku, isTrue);
      expect(
        picked!.token,
        'shizuku:/storage/emulated/0/Android/data/com.xunlei.downloadprovider/files/ThunderDownload',
      );
      expect(platform.requests, 0);
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [
    const Size(360, 640),
    const Size(800, 360),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets('folder browser fits $size dark=$dark with large text', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(app(ShizukuFixture(), dark: dark));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('使用此目录'), 200);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
