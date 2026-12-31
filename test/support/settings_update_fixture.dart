import 'package:jnext/features/update/app_update.dart';

/// UI-only phases; the production update transport has separate HTTP tests.
class SettingsUpdateFixture extends AppUpdateController {
  final calls = <String>[];
  static final release = AppRelease(
    '0.1.115',
    '## 版本说明\n\n- **界面适配**\n- `MD`\n\n![图示](https://example.invalid/release.png)',
    Uri.parse(
      'https://github.com/duoduo3697/javbus-next/releases/download/v0.1.115/jnext-arm64.apk',
    ),
    24 * 1024 * 1024,
  );
  @override
  UpdateState build() => const UpdateState();
  void show(String phase) {
    state = switch (phase) {
      'idle' => const UpdateState(),
      'checking' => const UpdateState(busy: true),
      'latest' => const UpdateState(checked: true, upToDate: true),
      'iosAvailable' => const UpdateState(
        checked: true,
        message: '发现新版本 v0.1.115',
      ),
      'failure' => const UpdateState(
        checked: true,
        message: '暂时无法读取发布信息，请稍后重试',
      ),
      'available' => UpdateState(release: release, checked: true),
      'downloading' => UpdateState(
        release: release,
        checked: true,
        busy: true,
        received: 12 * 1024 * 1024,
      ),
      'paused' => UpdateState(
        release: release,
        checked: true,
        received: 12 * 1024 * 1024,
      ),
      'complete' => UpdateState(
        release: release,
        checked: true,
        complete: true,
        received: release.size,
      ),
      _ => throw ArgumentError.value(phase),
    };
  }

  @override
  Future<void> check() async {
    calls.add('check');
    show('latest');
  }

  @override
  Future<void> start() async {
    calls.add('start');
    show('downloading');
  }

  @override
  void pause() {
    calls.add('pause');
    show('paused');
  }

  @override
  Future<bool> install() async {
    calls.add('install');
    return true;
  }
}
