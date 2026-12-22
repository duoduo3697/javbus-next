import 'dart:async';

import '../../shared/widgets/app_feedback.dart';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../shared/data/platform_actions.dart';
import '../profile/profile_widgets.dart' show inform;
import 'local_player_controls.dart';
import 'local_media_repository.dart';
import 'local_playback_session.dart';

Future<void> playLocalVideo(
  BuildContext context,
  LocalVideo video, {
  List<LocalVideo>? playlist,
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (_) => LocalPlayerPage(video: video, playlist: playlist),
  ),
);

class LocalPlayerPage extends ConsumerStatefulWidget {
  const LocalPlayerPage({super.key, required this.video, this.playlist});
  final LocalVideo video;
  final List<LocalVideo>? playlist;
  @override
  ConsumerState<LocalPlayerPage> createState() => _LocalPlayerPageState();
}

class _LocalPlayerPageState extends ConsumerState<LocalPlayerPage> {
  late final session = ref.read(localPlaybackProvider);
  late final StreamSubscription<void> _audioWarnings;
  @override
  void initState() {
    super.initState();
    _audioWarnings = session.audioWarnings.listen((_) {
      if (mounted) inform(context, '音频输出不可用，当前为静音播放');
    });
    unawaited(session.start(widget.video, widget.playlist));
  }

  @override
  void dispose() {
    unawaited(_audioWarnings.cancel());
    if (!session.background) unawaited(session.stop());
    unawaited(session.platform.resetBrightness().catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _capture() async {
    try {
      final actions = ref.read(platformActionsProvider);
      final bytes = await session.capture();
      await actions.saveImage(bytes);
      if (mounted) inform(context, '画面已保存到相册', kind: AppFeedbackKind.success);
    } catch (_) {
      if (mounted) inform(context, '截图未保存，请检查当前画面或相册权限后重试');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.black,
      ),
      child: PopScope(
        canPop: !session.locked,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (session.controller != null && session.current != null)
                  Video(
                    controller: session.controller!,
                    onExitFullscreen: () async {
                      if (!session.locked) await defaultExitNativeFullscreen();
                    },
                    pauseUponEnteringBackgroundMode: false,
                    resumeUponEnteringForegroundMode: false,
                    controls: (state) => LocalPlayerControls(
                      video: state,
                      player: session.player!,
                      name: session.current!.name,
                      initialBrightness: session.initialBrightness,
                      readVolume: session.platform.supportsSystemVolume
                          ? session.platform.volume
                          : null,
                      writeVolume: session.platform.setVolume,
                      onBrightness: (v) => unawaited(
                        session.platform
                            .setBrightness(v)
                            .catchError((Object _) {}),
                      ),
                      onBrightnessReset: () => unawaited(
                        session.platform.resetBrightness().catchError(
                          (Object _) {},
                        ),
                      ),
                      onExternalSubtitle: session.externalSubtitle,
                      onError: () {
                        if (mounted) inform(context, '播放操作未完成，请重试');
                      },
                      session: session,
                      onScreenshot: _capture,
                    ),
                  )
                else if (session.loading)
                  const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  )
                else if (session.error == null)
                  const Center(
                    child: Text('播放已停止', style: TextStyle(color: Colors.white)),
                  ),
                if (session.controller == null)
                  Align(
                    alignment: Alignment.topLeft,
                    child: IconButton(
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                    ),
                  ),
                if (session.error != null && !session.locked)
                  Align(
                    alignment: session.controller == null
                        ? Alignment.center
                        : Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.all(56),
                      child: ColoredBox(
                        color: Colors.black54,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                session.error!,
                                style: const TextStyle(color: Colors.white),
                              ),
                              if (session.playbackFailed)
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    TextButton(
                                      onPressed: session.loading
                                          ? null
                                          : session.retryPlayback,
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.white,
                                      ),
                                      child: const Text('重试播放'),
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        final router = GoRouter.maybeOf(
                                          context,
                                        );
                                        Navigator.of(context).pop();
                                        router?.push('/me/local-media');
                                      },
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.white,
                                      ),
                                      child: const Text('目录管理'),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Return to a session that remains alive after its player route is closed.
class LocalPlaybackBanner extends ConsumerWidget {
  const LocalPlaybackBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(localPlaybackProvider);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final file = session.current;
        if (!session.background || file == null) return const SizedBox.shrink();
        return ListTile(
          leading: const Icon(Icons.headphones),
          title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: const Text('后台播放'),
          onTap: () => unawaited(playLocalVideo(context, file)),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: session.player?.state.playing == true ? '暂停' : '继续播放',
                onPressed: () => unawaited(
                  session.player?.state.playing == true
                      ? session.pause()
                      : session.play(),
                ),
                icon: Icon(
                  session.player?.state.playing == true
                      ? Icons.pause
                      : Icons.play_arrow,
                ),
              ),
              IconButton(
                tooltip: '停止播放',
                onPressed: () => unawaited(session.stop()),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        );
      },
    );
  }
}
