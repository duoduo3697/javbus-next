import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/features/local_media/local_playback_session.dart';

import 'local_player_gestures_test.dart' show GestureVideoController;
import 'local_playback_session_test.dart' show SessionPlatform, SessionPlayer;
import 'local_media_test.dart' show video;
import 'support.dart' show MemoryStore;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('binding rotation preserves playback; actual background pauses without auto-resume', () async {
    final platform = SessionPlatform();
    final backend = SessionPlayer();
    final session = LocalPlaybackSession(
      LocalMediaRepository(MemoryStore(), platform),
      platform,
      createPlayer: () => Player(platformPlayer: backend),
      createController: GestureVideoController.new,
      connectAudio: (s) async => LocalAudioHandler(s),
    );
    await session.start(video);
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await Future<void>.delayed(Duration.zero);
    expect(backend.pauses, 0);
    expect(platform.resets, 0);
    expect(backend.state.playing, isTrue);
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);
    expect(backend.state.playing, isFalse);
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    expect(backend.state.playing, isFalse);
    await session.stop();
    session.dispose();
    await Future<void>.delayed(Duration.zero);
  });
}
