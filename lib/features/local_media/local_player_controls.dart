import 'dart:async';

// media_kit 2.x controls still use Flutter's legacy Material library.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../app/theme.dart';
import 'player_settings_overlay.dart';

enum _Panel { speed, audio, subtitle }

class LocalPlayerControls extends StatefulWidget {
  const LocalPlayerControls({
    super.key,
    required this.video,
    required this.player,
    required this.name,
    required this.initialBrightness,
    required this.onBrightness,
    required this.onBrightnessReset,
    required this.onExternalSubtitle,
    required this.onError,
  });

  final VideoState video;
  final Player player;
  final String name;
  final double initialBrightness;
  final ValueChanged<double> onBrightness;
  final VoidCallback onBrightnessReset;
  final Future<void> Function() onExternalSubtitle;
  final VoidCallback onError;

  @override
  State<LocalPlayerControls> createState() => _LocalPlayerControlsState();
}

class _LocalPlayerControlsState extends State<LocalPlayerControls> {
  _Panel? panel;
  final subscriptions = <StreamSubscription<dynamic>>[];

  @override
  void initState() {
    super.initState();
    for (final stream in <Stream<dynamic>>[
      widget.player.stream.rate,
      widget.player.stream.tracks,
      widget.player.stream.track,
    ]) {
      subscriptions.add(
        stream.listen((_) {
          if (mounted) setState(() {});
        }),
      );
    }
  }

  @override
  void dispose() {
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  void _close() => setState(() => panel = null);

  Future<void> _apply(Future<void> Function() action) async {
    _close();
    try {
      await action();
    } catch (_) {
      if (mounted) widget.onError();
    }
  }

  void _skip(int seconds) {
    final state = widget.player.state;
    unawaited(
      _apply(
        () => widget.player.seek(
          Duration(
            milliseconds: (state.position.inMilliseconds + seconds * 1000)
                .clamp(0, state.duration.inMilliseconds),
          ),
        ),
      ),
    );
  }

  Widget _button(String label, IconData icon, VoidCallback action) =>
      IconButton(
        tooltip: label,
        color: Colors.white,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        onPressed: action,
        icon: Icon(icon, size: 24),
      );

  List<PlayerSettingChoice> _choices() {
    final state = widget.player.state;
    return switch (panel!) {
      _Panel.speed => [
        for (final rate in [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0])
          (
            label: '$rate×',
            selected: state.rate == rate,
            onTap: () => unawaited(_apply(() => widget.player.setRate(rate))),
          ),
      ],
      _Panel.audio => [
        (
          label: '自动选择',
          selected: state.track.audio.id == 'auto',
          onTap: () => unawaited(
            _apply(() => widget.player.setAudioTrack(AudioTrack.auto())),
          ),
        ),
        for (final track in state.tracks.audio.where(
          (t) => !{'auto', 'no'}.contains(t.id),
        ))
          (
            label: _trackName(track.id, track.title, track.language),
            selected: state.track.audio.id == track.id,
            onTap: () =>
                unawaited(_apply(() => widget.player.setAudioTrack(track))),
          ),
      ],
      _Panel.subtitle => [
        (
          label: '关闭字幕',
          selected: state.track.subtitle.id == 'no',
          onTap: () => unawaited(
            _apply(() => widget.player.setSubtitleTrack(SubtitleTrack.no())),
          ),
        ),
        (
          label: '自动选择',
          selected: state.track.subtitle.id == 'auto',
          onTap: () => unawaited(
            _apply(() => widget.player.setSubtitleTrack(SubtitleTrack.auto())),
          ),
        ),
        for (final track in state.tracks.subtitle.where(
          (t) => !{'auto', 'no'}.contains(t.id),
        ))
          (
            label: _trackName(track.id, track.title, track.language),
            selected: state.track.subtitle.id == track.id,
            onTap: () =>
                unawaited(_apply(() => widget.player.setSubtitleTrack(track))),
          ),
        (
          label: '选择外挂字幕…',
          selected: false,
          onTap: () => unawaited(_apply(widget.onExternalSubtitle)),
        ),
      ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppTheme.dark.colors.primary;
    final fullscreen = isFullscreen(context);
    final controls =
        (fullscreen
                ? kDefaultMaterialVideoControlsThemeDataFullscreen
                : kDefaultMaterialVideoControlsThemeData)
            .copyWith(
              visibleOnMount: true,
              backdropColor: Colors.black.withValues(alpha: .5),
              buttonBarHeight: 56,
              topButtonBarMargin: const EdgeInsets.symmetric(horizontal: 8),
              bottomButtonBarMargin: const EdgeInsets.fromLTRB(16, 0, 8, 16),
              seekBarMargin: const EdgeInsets.fromLTRB(16, 0, 16, 72),
              seekBarPositionColor: accent,
              seekBarThumbColor: accent,
              initialVolume: widget.player.state.volume / 100,
              onVolumeChanged: (v) =>
                  unawaited(widget.player.setVolume(v * 100)),
              initialBrightness: widget.initialBrightness,
              onBrightnessChanged: widget.onBrightness,
              onBrightnessReset: widget.onBrightnessReset,
              controlsTransitionDuration:
                  MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              topButtonBar: [
                _button(fullscreen ? '退出全屏' : '返回', FLucideIcons.arrowLeft, () {
                  if (fullscreen) {
                    unawaited(exitFullscreen(context));
                  } else {
                    Navigator.of(context).pop();
                  }
                }),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      shadows: [Shadow(color: Colors.black, blurRadius: 4)],
                    ),
                  ),
                ),
              ],
              primaryButtonBar: [
                _button('快退 10 秒', FLucideIcons.rotateCcw, () => _skip(-10)),
                const SizedBox(width: 16),
                const Tooltip(
                  message: '播放或暂停',
                  child: MaterialPlayOrPauseButton(iconSize: 48),
                ),
                const SizedBox(width: 16),
                _button('快进 10 秒', FLucideIcons.rotateCw, () => _skip(10)),
              ],
              bottomButtonBar: [
                const Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: MaterialPositionIndicator(
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        shadows: [Shadow(color: Colors.black, blurRadius: 4)],
                      ),
                    ),
                  ),
                ),
                _button(
                  '播放倍速 · ${widget.player.state.rate}×',
                  FLucideIcons.gauge,
                  () => setState(() => panel = _Panel.speed),
                ),
                _button(
                  '音轨',
                  FLucideIcons.audioLines,
                  () => setState(() => panel = _Panel.audio),
                ),
                _button(
                  '字幕',
                  FLucideIcons.captions,
                  () => setState(() => panel = _Panel.subtitle),
                ),
                SizedBox(
                  width: 48,
                  height: 48,
                  child: Tooltip(
                    message: fullscreen ? '退出全屏' : '全屏',
                    child: const MaterialFullscreenButton(),
                  ),
                ),
              ],
            );
    return Theme(
      data: ThemeData(brightness: Brightness.dark, colorSchemeSeed: accent),
      child: Localizations.override(
        context: context,
        delegates: const [DefaultMaterialLocalizations.delegate],
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              ExcludeSemantics(
                excluding: panel != null,
                child: IgnorePointer(
                  ignoring: panel != null,
                  child: MaterialVideoControlsTheme(
                    normal: controls,
                    fullscreen: controls,
                    child: MaterialVideoControls(widget.video),
                  ),
                ),
              ),
              if (panel != null)
                PlayerSettingsOverlay(
                  title: switch (panel!) {
                    _Panel.speed => '播放倍速',
                    _Panel.audio => '音轨',
                    _Panel.subtitle => '字幕',
                  },
                  choices: _choices(),
                  compact: panel == _Panel.speed,
                  onClose: _close,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _trackName(String id, String? title, String? language) => [
  if (title?.isNotEmpty == true) title!,
  if (language?.isNotEmpty == true) language!,
].join(' · ').replaceFirst(RegExp(r'^$'), '轨道 $id');
