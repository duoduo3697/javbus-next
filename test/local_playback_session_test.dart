import 'dart:async';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/features/local_media/local_playback_session.dart';

import 'local_media_test.dart' show video, other;
import 'local_player_gestures_test.dart'
    show GesturePlayer, GestureVideoController;
import 'support.dart' show MemoryStore;

class SessionPlayer extends GesturePlayer {
  void reportError(String message) => errorController.add(message);

  bool disposed = false;
  int pauses = 0;
  final opened = <Media>[];
  void Function()? beforeOpen;
  @override
  Future<void> open(Playable media, {bool play = true}) async {
    await _activate(media as Media, play);
    state = state.copyWith(playlist: Playlist([media]));
  }

  Future<void> _activate(Media media, bool play) async {
    beforeOpen?.call();
    opened.add(media);
    state = state.copyWith(
      position: media.start ?? Duration.zero,
      duration: const Duration(seconds: 30),
      playing: play,
      completed: false,
    );
    completedController.add(false);
    playingController.add(play);
    durationController.add(state.duration);
  }

  @override
  Future<void> stop() async {
    state = state.copyWith(playing: false, completed: false);
    playingController.add(false);
  }

  @override
  Future<void> play() async {
    state = state.copyWith(playing: true, completed: false);
    completedController.add(false);
    playingController.add(true);
  }

  @override
  Future<void> pause() async {
    pauses++;
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  void complete() {
    state = state.copyWith(
      position: state.duration,
      completed: true,
      playing: false,
    );
    completedController.add(true);
    playingController.add(false);
  }

  @override
  Future<Uint8List?> screenshot({
    String? format = 'image/jpeg',
    bool includeLibassSubtitles = false,
  }) async => Uint8List.fromList([1, 2, 3]);
  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }
}

class SessionPlatform extends LocalMediaPlatform {
  final closed = <String>[];
  final opened = <String>[];
  String? fail;
  Completer<void>? waitOpen;
  int resets = 0;
  void Function()? interrupt;
  void Function(String)? unavailable;
  @override
  Future<({String uri, String lease})> open(LocalVideo file) async {
    await waitOpen?.future;
    if (fail == file.id) throw StateError('unreadable');
    final lease = '${file.id}:${opened.length}';
    opened.add(lease);
    return (uri: 'file:///sample.mp4', lease: lease);
  }

  @override
  Future<void> close(String lease) async {
    closed.add(lease);
  }

  @override
  Future<double> brightness() async => .5;
  @override
  Future<void> resetBrightness() async {
    resets++;
  }

  @override
  Future<bool> requestPlaybackFocus() async => true;
  @override
  Future<void> releasePlaybackFocus() async {}
  @override
  void onPlaybackPause(
    void Function()? callback, {
    void Function(String)? onUnavailable,
  }) {
    interrupt = callback;
    unavailable = onUnavailable;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SessionPlatform platform;
  late LocalMediaRepository repository;
  late LocalPlaybackSession session;
  late List<SessionPlayer> players;
  setUp(() {
    platform = SessionPlatform();
    repository = LocalMediaRepository(MemoryStore(), platform);
    players = [];
    session = LocalPlaybackSession(
      repository,
      platform,
      createPlayer: () {
        final p = SessionPlayer();
        players.add(p);
        return Player(platformPlayer: p);
      },
      createController: GestureVideoController.new,
      connectAudio: (s) async => LocalAudioHandler(s),
    );
  });
  tearDown(() async {
    await session.stop();
    session.dispose();
  });

  test(
    'sequential advances lazily, closes old lease and stops at the last item',
    () async {
      await session.start(video, [video, other]);
      expect(platform.opened, hasLength(1));
      players.single.complete();
      await Future<void>.delayed(Duration.zero);
      expect(session.current!.id, other.id);
      expect(platform.opened, hasLength(2));
      expect(platform.closed, [platform.opened.first]);
      players.single.complete();
      await Future<void>.delayed(Duration.zero);
      expect(session.current!.id, other.id);
      expect(platform.opened, hasLength(2));
      expect(await repository.position(video), Duration.zero);
      expect(await repository.position(other), Duration.zero);
    },
  );
  test('single loop restarts current; list loop wraps; manual next respects bounds', () async {
    await session.start(other, [video, other]);
    session.setRepeat(LocalRepeatMode.single);
    players.single.complete();
    await Future<void>.delayed(Duration.zero);
    expect(session.current!.id, other.id);
    expect(players.single.seeks.last, Duration.zero);
    expect(platform.opened, hasLength(1));
    session.setRepeat(LocalRepeatMode.loop);
    players.single.complete();
    await Future<void>.delayed(Duration.zero);
    expect(session.current!.id, video.id);
    expect(platform.closed, hasLength(1));
    await session.previous();
    expect(session.current!.id, other.id);
    session.setRepeat(LocalRepeatMode.sequential);
    await session.next();
    expect(session.current!.id, other.id);
  });
  test('switching keeps the media service loading and old read lease until open returns', () async {
    await session.start(video, [video, other]);
    await session.setBackground(true);
    final handler = LocalAudioHandler(session);
    players.single.beforeOpen = () {
      handler.update();
      expect(
        handler.playbackState.value.processingState,
        audio.AudioProcessingState.loading,
      );
      expect(handler.queue.value, hasLength(2));
      expect(platform.closed, isEmpty);
    };
    await session.next();
    expect(platform.closed, [platform.opened.first]);
    expect(session.current!.id, other.id);
  });
  test(
    'retry targets the failed next file and restores its own saved position',
    () async {
      await repository.savePosition(other, const Duration(seconds: 12));
      await session.start(video, [video, other]);
      platform.fail = other.id;
      await session.next();
      expect(session.playbackFailed, true);
      expect(session.current!.id, video.id);
      platform.fail = null;
      await session.retryPlayback();
      expect(session.current!.id, other.id);
      expect(players.single.opened.last.start, const Duration(seconds: 12));
      expect(session.playbackFailed, false);
      expect(session.error, isNull);
    },
  );
  test('failed next file retains current index and its lease', () async {
    await session.start(video, [video, other]);
    platform.fail = other.id;
    await session.next();
    expect(session.current!.id, video.id);
    expect(session.error, isNotNull);
    expect(platform.closed, isEmpty);
    expect(session.ready, isTrue);
    platform.fail = null;
    await session.next();
    expect(session.current!.id, other.id);
    expect(session.error, isNull);
  });
  test(
    'audio output loss warns once per file without hiding playback failures',
    () async {
      var warnings = 0;
      final subscription = session.audioWarnings.listen((_) => warnings++);
      addTearDown(subscription.cancel);
      const audioError = 'Could not open/initialize audio device -> no sound.';
      await session.start(video, [video, other]);
      final player = players.single;
      player.reportError(audioError);
      player.reportError(audioError);
      await Future<void>.delayed(Duration.zero);
      expect(warnings, 1);
      expect(session.playbackFailed, isFalse);
      expect(session.error, isNull);
      expect(player.state.playing, isTrue);
      await session.next();
      player.reportError(audioError);
      await Future<void>.delayed(Duration.zero);
      expect(warnings, 2);
      player.reportError('Failed to initialize video decoder');
      await Future<void>.delayed(Duration.zero);
      expect(session.playbackFailed, isTrue);
      expect(session.error, contains('播放失败'));
    },
  );
  test(
    'stop during an open eventually releases all leases and decoder',
    () async {
      platform.waitOpen = Completer();
      final opening = session.start(video);
      await Future<void>.delayed(Duration.zero);
      final stopping = session.stop();
      platform.waitOpen!.complete();
      await opening;
      await stopping;
      expect(session.current, isNull);
      expect(platform.closed, platform.opened);
      expect(players.single.disposed, isTrue);
    },
  );
  test('background opt-in keeps playback through hidden; remote controls and stop work', () async {
    await session.start(video, [video, other]);
    await session.setBackground(true);
    final handler = LocalAudioHandler(session);
    session.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await Future<void>.delayed(Duration.zero);
    expect(players.single.state.playing, isTrue);
    await handler.pause();
    expect(players.single.state.playing, isFalse);
    await handler.play();
    expect(players.single.state.playing, isTrue);
    await handler.skipToNext();
    expect(session.current!.id, other.id);
    await handler.setRepeatMode(audio.AudioServiceRepeatMode.all);
    expect(session.repeat, LocalRepeatMode.loop);
    await handler.onTaskRemoved();
    expect(session.current, isNull);
    expect(platform.closed, platform.opened);
    expect(session.background, isFalse);
  });
  test('inactive preserves playback, real background pauses without opt-in and does not auto-resume', () async {
    await session.start(video);
    session.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await Future<void>.delayed(Duration.zero);
    expect(players.single.pauses, 0);
    expect(platform.resets, 0);
    session.didChangeAppLifecycleState(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);
    expect(players.single.state.playing, isFalse);
    expect(platform.resets, greaterThan(0));
    session.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(players.single.state.playing, isFalse);
    await session.setBackground(true);
    await session.play();
    session.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await session.setBackground(false);
    expect(players.single.state.playing, isFalse);
  });
  test(
    'background initialization failure keeps foreground playback usable',
    () async {
      await session.stop();
      session.dispose();
      final backend = SessionPlayer();
      session = LocalPlaybackSession(
        repository,
        platform,
        createPlayer: () => Player(platformPlayer: backend),
        createController: GestureVideoController.new,
        connectAudio: (_) async => throw StateError('service unavailable'),
      );
      await session.start(video);
      await session.setBackground(true);
      expect(session.background, isFalse);
      expect(session.error, contains('后台播放'));
      expect(backend.state.playing, isTrue);
      session.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await Future<void>.delayed(Duration.zero);
      expect(backend.state.playing, isFalse);
    },
  );
  test(
    'backgrounding while opening cannot start playback without opt-in',
    () async {
      platform.waitOpen = Completer<void>();
      final starting = session.start(video);
      await Future<void>.delayed(Duration.zero);
      session.didChangeAppLifecycleState(AppLifecycleState.hidden);
      platform.waitOpen!.complete();
      await starting;
      expect(session.ready, isTrue);
      expect(players.single.state.playing, isFalse);
    },
  );
  test(
    'access loss pauses, capture uses decoder, explicit stop clears lock',
    () async {
      await session.start(video);
      expect(await session.capture(), [1, 2, 3]);
      session.setLocked(true);
      platform.interrupt!();
      platform.unavailable!('授权失效');
      await Future<void>.delayed(Duration.zero);
      expect(players.single.state.playing, isFalse);
      expect(session.error, '授权失效');
      await session.stop();
      expect(session.locked, isFalse);
      await expectLater(session.capture(), throwsStateError);
    },
  );
}
