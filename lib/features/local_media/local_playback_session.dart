import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'local_media_repository.dart';

enum LocalRepeatMode { sequential, single, loop }

final localPlaybackProvider = Provider<LocalPlaybackSession>((ref) {
  final session = LocalPlaybackSession(
    ref.read(localMediaProvider),
    ref.read(localMediaPlatformProvider),
  );
  ref.onDispose(session.dispose);
  return session;
});

/// Owns one decoder and only the current file's read lease, independently of UI routes.
class LocalPlaybackSession extends ChangeNotifier with WidgetsBindingObserver {
  LocalPlaybackSession(
    this.repository,
    this.platform, {
    Player Function()? createPlayer,
    VideoController Function(Player)? createController,
    Future<LocalAudioHandler> Function(LocalPlaybackSession)? connectAudio,
  }) : _createPlayer =
           createPlayer ??
           (() {
             MediaKit.ensureInitialized();
             return Player();
           }),
       _createController = createController ?? VideoController.new,
       _connectAudio = connectAudio ?? _connect {
    WidgetsBinding.instance.addObserver(this);
  }
  final LocalMediaRepository repository;
  final LocalMediaPlatform platform;
  final Player Function() _createPlayer;
  final VideoController Function(Player) _createController;
  final Future<LocalAudioHandler> Function(LocalPlaybackSession) _connectAudio;
  Player? player;
  VideoController? controller;
  List<LocalVideo> files = const [];
  int index = -1;
  LocalVideo? get current =>
      index >= 0 && index < files.length ? files[index] : null;
  LocalRepeatMode repeat = LocalRepeatMode.sequential;
  bool background = false, locked = false, loading = false, ready = false;
  String? error;
  bool playbackFailed = false;
  final _audioWarnings = StreamController<void>.broadcast();
  Stream<void> get audioWarnings => _audioWarnings.stream;
  bool _audioWarningSent = false;
  LocalVideo? _retryFile;
  List<LocalVideo>? _retryFiles;
  double initialBrightness = .5;
  bool _disposed = false, _hidden = false;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _leases = <String>[];
  Future<void> _pending = Future.value();
  Future<LocalAudioHandler>? _connecting;
  LocalAudioHandler? _audio;
  DateTime? _lastSave;
  int _reportedSecond = -1;

  static Future<LocalAudioHandler> _connect(LocalPlaybackSession session) =>
      audio.AudioService.init<LocalAudioHandler>(
        builder: () => LocalAudioHandler(session),
        config: const audio.AudioServiceConfig(
          androidNotificationChannelId: 'io.github.jnext.local_playback',
          androidNotificationChannelName: '本地影片播放',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
        ),
      );
  bool get canPrevious =>
      files.length > 1 && (index > 0 || repeat == LocalRepeatMode.loop);
  bool get canNext =>
      files.length > 1 &&
      (index < files.length - 1 || repeat == LocalRepeatMode.loop);
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _publish() => _audio?.update();
  Future<void> _run(Future<void> Function() action, String failure) {
    final next = _pending.then((_) async {
      if (_disposed) return;
      try {
        await action();
      } catch (e) {
        error = e is PlatformException ? e.message ?? failure : failure;
        _changed();
      }
    });
    _pending = next;
    return next;
  }

  Future<void> start(LocalVideo selected, [List<LocalVideo>? playlist]) => _run(
    () async {
      if (current?.id == selected.id && ready) return;
      final seen = <String>{};
      final candidates = [
        for (final file in playlist ?? [selected])
          if (file.available && seen.add(file.id)) file,
      ];
      if (!candidates.any((v) => v.id == selected.id)) candidates.add(selected);
      await _load(
        candidates,
        candidates.indexWhere((v) => v.id == selected.id),
        resume: true,
      );
    },
    '无法启动播放，请确认文件仍存在且格式受支持',
  );

  void _ensurePlayer() {
    if (player != null) return;
    final value = player = _createPlayer();
    controller = _createController(value);
    platform.onPlaybackPause(
      () => unawaited(value.pause()),
      onUnavailable: (message) {
        playbackFailed = true;
        error = message;
        _changed();
      },
    );
    _subscriptions.add(
      value.stream.playing.listen((playing) async {
        try {
          if (playing) {
            if (!await platform.requestPlaybackFocus()) await value.pause();
          } else {
            await platform.releasePlaybackFocus();
          }
        } catch (_) {
          await value.pause();
        }
        _publish();
        _changed();
      }),
    );
    _subscriptions.add(
      value.stream.error.listen((event) {
        // mpv can keep decoding video even when no audio output is available.
        if (event == 'Could not open/initialize audio device -> no sound.') {
          if (!_audioWarningSent && !playbackFailed && !_disposed) {
            _audioWarningSent = true;
            _audioWarnings.add(null);
          }
          return;
        }
        if (loading) return;
        playbackFailed = true;
        error = '播放失败，文件可能无法解码；可重试，或返回检查文件和目录授权';
        _publish();
        _changed();
      }),
    );
    _subscriptions.add(value.stream.duration.listen((_) => _publish()));
    _subscriptions.add(value.stream.rate.listen((_) => _publish()));
    _subscriptions.add(
      value.stream.position.listen((position) {
        if (!ready || loading || current == null) return;
        if (_reportedSecond != position.inSeconds) {
          _reportedSecond = position.inSeconds;
          _publish();
        }
        final now = DateTime.now();
        if (position > Duration.zero &&
            (_lastSave == null || now.difference(_lastSave!).inSeconds >= 5)) {
          _lastSave = now;
          final file = current!;
          unawaited(
            repository
                .savePosition(file, position, duration: value.state.duration)
                .catchError((Object _) {
                  error = '播放进度未保存，请检查本机存储空间';
                  _changed();
                }),
          );
        }
      }),
    );
    _subscriptions.add(
      value.stream.completed.listen((completed) {
        if (completed && ready && !loading) {
          unawaited(
            _run(() async {
              if (current == null) return;
              await repository.savePosition(current!, Duration.zero);
              if (repeat == LocalRepeatMode.single) {
                await value.seek(Duration.zero);
                await value.play();
              } else if (index + 1 < files.length ||
                  repeat == LocalRepeatMode.loop) {
                await _load(files, (index + 1) % files.length);
              }
              _publish();
            }, '下一部无法播放，请检查文件或重新授权'),
          );
        }
      }),
    );
  }

  Future<void> _save() async {
    final file = current;
    final value = player;
    if (file != null && value != null && ready) {
      await repository.savePosition(
        file,
        value.state.completed ? Duration.zero : value.state.position,
        duration: value.state.duration,
      );
    }
  }

  Future<void> _closeLeases([List<String>? previous]) async {
    for (final lease in previous ?? _leases.toList()) {
      try {
        await platform.close(lease);
      } catch (_) {
        /* Host may be shutting down. */
      }
      _leases.remove(lease);
    }
  }

  Future<void> _load(
    List<LocalVideo> list,
    int target, {
    bool resume = false,
  }) async {
    _retryFile = list[target];
    _retryFiles = list;
    loading = true;
    playbackFailed = false;
    error = null;
    _publish();
    _changed();
    String? acquired;
    try {
      final file = list[target];
      final access = await platform.open(file);
      acquired = access.lease;
      await _save();
      final position = resume ? await repository.position(file) : Duration.zero;
      _ensurePlayer();
      final rate = player!.state.rate;
      final previous = _leases.toList();
      _leases.add(access.lease);
      acquired = null;
      ready = false;
      files = List.unmodifiable(list);
      index = target;
      _lastSave = null;
      initialBrightness = await platform.brightness();
      _audioWarningSent = false;
      await player!.open(
        Media(access.uri, start: position),
        play: !_hidden || background,
      );
      await _closeLeases(previous);
      await player!.setRate(rate);
      ready = true;
    } catch (_) {
      playbackFailed = true;
      rethrow;
    } finally {
      if (acquired != null) {
        try {
          await platform.close(acquired);
        } catch (_) {}
      }
      loading = false;
      _publish();
      _changed();
    }
  }

  Future<void> retryPlayback() => _run(() async {
    final file = _retryFile;
    final list = _retryFiles;
    if (file == null || list == null) return;
    await _load(list, list.indexWhere((v) => v.id == file.id), resume: true);
  }, '播放仍未完成，请检查文件、目录授权或格式支持');

  Future<void> select(int target) => _run(() async {
    if (target >= 0 && target < files.length && target != index) {
      await _load(files, target, resume: true);
    }
  }, '所选文件无法播放，请检查文件或重新授权');
  Future<void> next() => _run(() async {
    if (canNext) await _load(files, (index + 1) % files.length);
  }, '下一部无法播放，请检查文件或重新授权');
  Future<void> previous() => _run(() async {
    if (canPrevious) {
      await _load(files, (index - 1 + files.length) % files.length);
    }
  }, '上一部无法播放，请检查文件或重新授权');
  void setRepeat(LocalRepeatMode value) {
    repeat = value;
    _publish();
    _changed();
  }

  void setLocked(bool value) {
    locked = value;
    _changed();
  }

  Future<void> setBackground(bool value) => _run(() async {
    if (value && _audio == null) {
      try {
        _connecting ??= _connectAudio(this);
        _audio = await _connecting;
      } catch (_) {
        _connecting = null;
        rethrow;
      }
    }
    background = value;
    if (!value && _hidden) await player?.pause();
    _publish();
    _changed();
  }, '后台播放未能开启，请重试');
  Future<void> play() => _run(() async {
    if (!ready || player == null) return;
    if (player!.state.completed) await player!.seek(Duration.zero);
    await player!.play();
  }, '播放未能恢复，请检查文件和授权');
  Future<void> pause() async {
    await player?.pause();
    _publish();
  }

  Future<void> seek(Duration position) async {
    final value = player;
    if (value != null && ready) {
      await value.seek(
        Duration(
          milliseconds: position.inMilliseconds.clamp(
            0,
            value.state.duration.inMilliseconds,
          ),
        ),
      );
    }
    _publish();
  }

  Future<void> externalSubtitle() => _run(() async {
    final subtitle = await platform.pickSubtitle();
    if (subtitle == null) return;
    if (player == null || !ready) {
      await platform.close(subtitle.lease);
      return;
    }
    _leases.add(subtitle.lease);
    await player!.setSubtitleTrack(SubtitleTrack.uri(subtitle.uri));
  }, '字幕未能加载，请检查所选文件');
  Future<Uint8List> capture() async {
    if (!ready || player == null) throw StateError('还没有可截取的视频画面');
    final bytes = await player!.screenshot(format: 'image/png');
    if (bytes == null || bytes.isEmpty) throw StateError('当前画面无法截取，请稍后重试');
    return bytes;
  }

  Future<void> stop() => _run(_stop, '播放未能停止，请重试');
  Future<void> _stop() async {
    try {
      await _save();
    } catch (_) {
      /* Earlier saves remain available. */
    }
    ready = false;
    background = false;
    locked = false;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    platform.onPlaybackPause(null);
    final value = player;
    player = null;
    controller = null;
    try {
      await value?.dispose();
    } finally {
      await _closeLeases();
      try {
        await platform.releasePlaybackFocus();
      } catch (_) {}
      try {
        await platform.resetBrightness();
      } catch (_) {}
      files = const [];
      index = -1;
      error = null;
      _publish();
      _changed();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _hidden = false;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _hidden = true;
      if (!background) unawaited(pause());
      unawaited(platform.resetBrightness().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    unawaited(_audioWarnings.close());
    unawaited(_pending.then((_) => _stop()));
    super.dispose();
  }
}

class LocalAudioHandler extends audio.BaseAudioHandler {
  LocalAudioHandler(this.session);
  final LocalPlaybackSession session;
  void update() {
    final file = session.current;
    final value = session.player;
    final active =
        session.background &&
        file != null &&
        value != null &&
        (session.ready || session.loading);
    queue.add(
      active
          ? [
              for (var i = 0; i < session.files.length; i++)
                audio.MediaItem(id: 'local:$i', title: session.files[i].name),
            ]
          : const [],
    );
    mediaItem.add(
      active
          ? audio.MediaItem(
              id: 'local:${session.index}',
              title: file.name,
              duration: value.state.duration,
            )
          : null,
    );
    playbackState.add(
      audio.PlaybackState(
        controls: active
            ? [
                if (session.canPrevious) audio.MediaControl.skipToPrevious,
                value.state.playing
                    ? audio.MediaControl.pause
                    : audio.MediaControl.play,
                if (session.canNext) audio.MediaControl.skipToNext,
                audio.MediaControl.stop,
              ]
            : const [],
        systemActions: active
            ? const {audio.MediaAction.seek, audio.MediaAction.skipToQueueItem}
            : const {},
        processingState: !active
            ? audio.AudioProcessingState.idle
            : session.loading
            ? audio.AudioProcessingState.loading
            : value.state.completed
            ? audio.AudioProcessingState.completed
            : audio.AudioProcessingState.ready,
        playing: active && value.state.playing,
        updatePosition: active ? value.state.position : Duration.zero,
        bufferedPosition: active ? value.state.buffer : Duration.zero,
        speed: active ? value.state.rate : 1,
        queueIndex: active ? session.index : null,
        repeatMode: switch (session.repeat) {
          LocalRepeatMode.sequential => audio.AudioServiceRepeatMode.none,
          LocalRepeatMode.single => audio.AudioServiceRepeatMode.one,
          LocalRepeatMode.loop => audio.AudioServiceRepeatMode.all,
        },
      ),
    );
  }

  @override
  Future<void> play() => session.play();
  @override
  Future<void> pause() => session.pause();
  @override
  Future<void> stop() => session.stop();
  @override
  Future<void> seek(Duration position) => session.seek(position);
  @override
  Future<void> skipToNext() => session.next();
  @override
  Future<void> skipToPrevious() => session.previous();
  @override
  Future<void> skipToQueueItem(int index) => session.select(index);
  @override
  Future<void> setRepeatMode(audio.AudioServiceRepeatMode repeatMode) async =>
      session.setRepeat(switch (repeatMode) {
        audio.AudioServiceRepeatMode.one => LocalRepeatMode.single,
        audio.AudioServiceRepeatMode.all => LocalRepeatMode.loop,
        _ => LocalRepeatMode.sequential,
      });
  @override
  Future<void> onTaskRemoved() => session.stop();
  @override
  Future<void> onNotificationDeleted() => session.stop();
}
