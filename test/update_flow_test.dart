import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/update/app_update.dart';
import 'package:jnext/shared/data/platform_actions.dart';

import 'javbus_test.dart' show FixtureAdapter, body;

class UpdatePlatform extends PlatformActions {
  UpdatePlatform(this.path);
  final String path;
  int installs = 0, verified = 0;
  @override
  Future<Map<String, String>> systemInfo() async => {'version': '0.1.0+1'};
  @override
  Future<String> updateDirectory() async => path;
  @override
  Future<void> verifyApk(
    String path, {
    String? sha256,
    bool requireNewer = true,
  }) async {
    verified++;
    if (!listEquals(await File(path).readAsBytes(), [1, 2, 3, 4])) {
      throw StateError('wrong bytes');
    }
  }

  @override
  Future<bool> installApk(String path) async {
    installs++;
    return true;
  }
}

class _ChunkPlatform extends UpdatePlatform {
  _ChunkPlatform(super.path);
  @override
  Future<void> verifyApk(
    String path, {
    String? sha256,
    bool requireNewer = true,
  }) async {
    verified++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('APK progress', () {
    const size = 512;
    late ProviderContainer container;
    late AppUpdateController controller;
    late Directory temp;
    late File target;
    late _ChunkPlatform platform;
    late Stream<Uint8List> chunks;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('jnext-progress-');
      target = File('${temp.path}/update.apk');
      platform = _ChunkPlatform(temp.path);
      final adapter = FixtureAdapter((request) {
        if (request.uri.host != 'api.github.com') {
          return ResponseBody(chunks, 200);
        }
        return body(
          jsonEncode({
            'tag_name': 'v0.2.0',
            'assets': [
              {
                'name': 'jnext-arm64.apk',
                'size': size,
                'browser_download_url': 'https://github.com/duoduo3697/javbus-next/releases/download/v0.2.0/jnext-arm64.apk',
              },
            ],
          }),
          headers: {
            'content-type': ['application/json'],
          },
        );
      });
      container = ProviderContainer(
        overrides: [
          platformActionsProvider.overrideWithValue(platform),
          updateHttpFactoryProvider.overrideWithValue(
            () => Dio()..httpClientAdapter = adapter,
          ),
        ],
      );
      controller = container.read(appUpdateProvider.notifier);
      await controller.check();
    });
    tearDown(() async {
      container.dispose();
      await temp.delete(recursive: true);
    });

    test(
      'a burst of small chunks keeps every byte and coalesces notifications',
      () async {
        final bytes = Uint8List.fromList(List.generate(size, (i) => i % 256));
        chunks = Stream.fromIterable(bytes.map((b) => Uint8List.fromList([b])));
        final progress = <int>[];
        container.listen(appUpdateProvider, (_, next) {
          if (next.busy && next.received > 0) progress.add(next.received);
        });
        await controller.start();
        expect(await target.readAsBytes(), bytes);
        expect(platform.verified, 1);
        expect(container.read(appUpdateProvider).complete, isTrue);
        expect(progress.first, 1);
        expect(progress.last, size);
        expect(progress.length, lessThan(32));
      },
    );

    test(
      'background pause reports the file length even between notifications',
      () async {
        final stream = StreamController<Uint8List>();
        chunks = stream.stream;
        final downloading = controller.start();
        stream.add(Uint8List.fromList([1]));
        stream.add(Uint8List.fromList([2, 3]));
        for (var i = 0; i < 200; i++) {
          if (await target.exists() && await target.length() == 3) break;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        controller.didChangeAppLifecycleState(AppLifecycleState.paused);
        await downloading;
        await stream.close();
        final paused = container.read(appUpdateProvider);
        expect(paused.busy, isFalse);
        expect(paused.message, contains('暂停'));
        expect(paused.received, 3);
        expect(await target.readAsBytes(), [1, 2, 3]);
        expect(platform.verified, 0);
      },
    );

    test(
      'a truncated stream reports its exact offset without verifying',
      () async {
        chunks = Stream.fromIterable([Uint8List(1), Uint8List(100)]);
        await controller.start();
        final failed = container.read(appUpdateProvider);
        expect(failed.received, 101);
        expect(failed.message, contains('未完整'));
        expect(failed.complete, isFalse);
        expect(platform.verified, 0);
      },
    );
  });

  test('manual update resumes from confirmed Range, verifies then exposes installer', () async {
    final temp = await Directory.systemTemp.createTemp('jnext-update-test');
    addTearDown(() => temp.delete(recursive: true));
    const url =
        'https://github.com/duoduo3697/javbus-next/releases/download/v1/jnext-arm64.apk';
    await File('${temp.path}/update.apk').writeAsBytes([1, 2]);
    await File('${temp.path}/update.json').writeAsString(
      jsonEncode({'url': url, 'size': 4, 'sha256': null, 'etag': '"fixture"'}),
    );
    final adapter = FixtureAdapter((r) {
      if (r.uri.host == 'api.github.com') {
        expect(
          r.uri.toString(),
          'https://api.github.com/repos/duoduo3697/javbus-next/releases/latest',
        );
        expect(
          r.headers.keys.map((key) => key.toLowerCase()),
          isNot(contains('authorization')),
        );
        expect(
          r.headers.keys.map((key) => key.toLowerCase()),
          isNot(contains('cookie')),
        );
        return body(
          jsonEncode({
            'name': '新版本',
            'tag_name': 'v0.2.0',
            'assets': [
              {
                'name': 'jnext-arm64.apk',
                'size': 4,
                'browser_download_url': url,
              },
            ],
          }),
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      expect(r.headers['Range'], 'bytes=2-');
      expect(r.headers['If-Range'], '"fixture"');
      return ResponseBody.fromBytes(
        [3, 4],
        206,
        headers: {
          'content-range': ['bytes 2-3/4'],
          'etag': ['"fixture"'],
          'content-length': ['2'],
        },
      );
    });
    final platform = UpdatePlatform(temp.path);
    final container = ProviderContainer(
      overrides: [
        platformActionsProvider.overrideWithValue(platform),
        updateHttpFactoryProvider.overrideWithValue(
          () => Dio(
            BaseOptions(followRedirects: false, validateStatus: (_) => true),
          )..httpClientAdapter = adapter,
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(appUpdateProvider.notifier);
    expect(adapter.calls, isEmpty);
    await controller.check();
    expect(container.read(appUpdateProvider).received, 2);
    await controller.start();
    expect(container.read(appUpdateProvider).complete, true);
    expect(platform.verified, 1);
    expect(platform.installs, 0);
    await controller.install();
    expect(platform.installs, 1);
  });
  test(
    'iOS reports a newer release without preparing an Android download',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final adapter = FixtureAdapter(
        (_) => body(
          jsonEncode({'tag_name': 'v0.2.0', 'assets': []}),
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        ),
      );
      final container = ProviderContainer(
        overrides: [
          platformActionsProvider.overrideWithValue(UpdatePlatform('/unused')),
          updateHttpFactoryProvider.overrideWithValue(
            () => Dio()..httpClientAdapter = adapter,
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(appUpdateProvider.notifier).check();
      final state = container.read(appUpdateProvider);
      expect(state.checked, isTrue);
      expect(state.release, isNull);
      expect(state.message, '发现新版本 v0.2.0');
      expect(adapter.calls.length, 1);
    },
  );
  test('an already installed release never offers a redundant APK', () async {
    final adapter = FixtureAdapter(
      (_) => body(
        jsonEncode({'tag_name': 'v0.1.0', 'assets': []}),
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      ),
    );
    final c = ProviderContainer(
      overrides: [
        platformActionsProvider.overrideWithValue(UpdatePlatform('/unused')),
        updateHttpFactoryProvider.overrideWithValue(
          () => Dio()..httpClientAdapter = adapter,
        ),
      ],
    );
    addTearDown(c.dispose);
    await c.read(appUpdateProvider.notifier).check();
    expect(c.read(appUpdateProvider).release, null);
    expect(c.read(appUpdateProvider).message, '当前已是最新版本');
    expect(adapter.calls.length, 1);
  });
  test(
    '404 source reports unavailable and never offers a fake update',
    () async {
      final adapter = FixtureAdapter((_) => body('{}', status: 404));
      final c = ProviderContainer(
        overrides: [
          updateHttpFactoryProvider.overrideWithValue(
            () =>
                Dio(BaseOptions(validateStatus: (_) => true))
                  ..httpClientAdapter = adapter,
          ),
        ],
      );
      addTearDown(c.dispose);
      await c.read(appUpdateProvider.notifier).check();
      expect(c.read(appUpdateProvider).release, null);
      expect(c.read(appUpdateProvider).message, contains('尚无'));
    },
  );
  test('background lifecycle blocks downloading and installation', () async {
    final adapter = FixtureAdapter((_) => body('{}'));
    final c = ProviderContainer(
      overrides: [
        updateHttpFactoryProvider.overrideWithValue(
          () => Dio()..httpClientAdapter = adapter,
        ),
      ],
    );
    addTearDown(c.dispose);
    final controller = c.read(appUpdateProvider.notifier);
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    await controller.start();
    expect(adapter.calls, isEmpty);
    await expectLater(controller.install(), throwsException);
  });
}
