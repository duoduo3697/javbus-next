import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'local_player_controls.dart';
import 'local_media_repository.dart';

Future<void> playLocalVideo(BuildContext context, LocalVideo video) =>
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(builder: (_) => LocalPlayerPage(video: video)),
    );

class LocalPlayerPage extends ConsumerStatefulWidget {
  const LocalPlayerPage({super.key, required this.video});
  final LocalVideo video;
  @override
  ConsumerState<LocalPlayerPage> createState() => _LocalPlayerPageState();
}

class _LocalPlayerPageState extends ConsumerState<LocalPlayerPage>
    with WidgetsBindingObserver {
  Player? player;
  VideoController? controller;
  late final repository = ref.read(localMediaProvider);
  late final platform = ref.read(localMediaPlatformProvider);
  final subscriptions = <StreamSubscription<dynamic>>[];
  final leases = <String>[];
  String? error;
  bool ready = false;
  DateTime? lastSave;
  double initialBrightness = .5;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final access = await platform.open(widget.video);
      if (!mounted) {
        await platform.close(access.lease);
        return;
      }
      leases.add(access.lease);
      final position = await repository.position(widget.video);
      if (!mounted) return;
      initialBrightness = await platform.brightness();
      if (!mounted) return;
      MediaKit.ensureInitialized();
      final value = player = Player();
      platform.onPlaybackPause(
        () => unawaited(value.pause()),
        onUnavailable: (message) {
          if (mounted) setState(() => error = message);
        },
      );
      subscriptions.add(
        value.stream.playing.listen((playing) async {
          try {
            if (playing) {
              final granted = await platform.requestPlaybackFocus();
              if (!mounted) return;
              if (!granted) await value.pause();
            } else {
              await platform.releasePlaybackFocus();
            }
          } catch (_) {
            if (mounted) unawaited(value.pause());
          }
        }),
      );
      controller = VideoController(value);
      subscriptions.add(
        value.stream.error.listen((_) {
          if (mounted) setState(() => error = '播放失败，文件可能不可读或格式不受支持');
        }),
      );
      subscriptions.add(
        value.stream.position.listen((position) {
          if (!ready || position <= Duration.zero) return;
          final now = DateTime.now();
          if (lastSave == null || now.difference(lastSave!).inSeconds >= 5) {
            lastSave = now;
            unawaited(
              repository.savePosition(widget.video, position).catchError((
                Object _,
              ) {
                if (mounted) setState(() => error = '播放进度未保存，请检查本机存储空间');
              }),
            );
          }
        }),
      );
      await value.open(Media(access.uri, start: position));
      if (mounted) setState(() => ready = true);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is PlatformException
              ? e.message ?? '无法读取文件，请重新授权目录'
              : '无法启动播放器，请确认文件仍存在且已下载到本机',
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      unawaited(player?.pause());
      unawaited(platform.resetBrightness().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    platform.onPlaybackPause(null);
    final value = player;
    final position = value?.state.completed == true
        ? Duration.zero
        : value?.state.position;
    unawaited(() async {
      try {
        if (ready && position != null) {
          await repository.savePosition(widget.video, position);
        }
      } catch (_) {
        /* Earlier periodic saves remain available. */
      }
      try {
        await value?.dispose();
      } finally {
        try {
          await platform.resetBrightness();
        } catch (_) {
          /* Host may be closing. */
        }
        try {
          await platform.releasePlaybackFocus();
        } catch (_) {
          /* Host may be closing. */
        }
        for (final lease in leases) {
          try {
            await platform.close(lease);
          } catch (_) {
            /* Host may be closing. */
          }
        }
      }
    }());
    super.dispose();
  }

  Future<void> _externalSubtitle() async {
    final subtitle = await platform.pickSubtitle();
    if (subtitle == null) return;
    if (!mounted) {
      await platform.close(subtitle.lease);
      return;
    }
    leases.add(subtitle.lease);
    await player!.setSubtitleTrack(SubtitleTrack.uri(subtitle.uri));
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.black,
    ),
    child: Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (controller != null)
              Video(
                controller: controller!,
                resumeUponEnteringForegroundMode: false,
                controls: (state) => LocalPlayerControls(
                  video: state,
                  player: player!,
                  name: widget.video.name,
                  initialBrightness: initialBrightness,
                  onBrightness: (value) => unawaited(
                    platform.setBrightness(value).catchError((Object _) {}),
                  ),
                  onBrightnessReset: () => unawaited(
                    platform.resetBrightness().catchError((Object _) {}),
                  ),
                  onExternalSubtitle: _externalSubtitle,
                  onError: () {
                    if (mounted) setState(() => error = '播放设置未完成，请重试');
                  },
                ),
              )
            else if (error == null)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            if (controller == null)
              Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                ),
              ),
            if (error != null)
              Align(
                alignment: controller == null
                    ? Alignment.center
                    : Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.all(56),
                  child: ColoredBox(
                    color: Colors.black54,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        error!,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
