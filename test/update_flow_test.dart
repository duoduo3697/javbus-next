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
    if (await File(path).readAsBytes() != [1, 2, 3, 4]) {
      final bytes = await File(path).readAsBytes();
      if (bytes.join() != '1234') throw StateError('wrong bytes');
    }
  }

  @override
  Future<bool> installApk(String path) async {
    installs++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
      expect(state.message, contains('v0.2.0'));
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
