import 'dart:async';

// media_kit 2.x controls still use Flutter's legacy Material library.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../app/theme.dart';
import 'player_settings_overlay.dart';
import 'local_playback_session.dart';
import 'local_player_surface.dart';

enum _Panel { speed, audio, subtitle, queue, repeat }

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
    required this.readVolume,
    required this.writeVolume,
    this.session,
    this.onScreenshot,
  });

  final VideoState video;
  final Player player;
  final String name;
  final double initialBrightness;
  final ValueChanged<double> onBrightness;
  final VoidCallback onBrightnessReset;
  final Future<void> Function() onExternalSubtitle;
  final VoidCallback onError;
  final Future<double> Function()? readVolume;
  final Future<double> Function(double) writeVolume;
  final LocalPlaybackSession? session;
  final Future<void> Function()? onScreenshot;

  @override
  State<LocalPlayerControls> createState() => _LocalPlayerControlsState();
}

class _LocalPlayerControlsState extends State<LocalPlayerControls> {
  _Panel? panel;
  final subscriptions = <StreamSubscription<dynamic>>[];
  final capturing = ValueNotifier(false);
  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.session?.addListener(_refresh);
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
    widget.session?.removeListener(_refresh);
    capturing.dispose();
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

  Future<void> _capture() async {
    if (capturing.value || widget.onScreenshot == null) return;
    capturing.value = true;
    try {
      await widget.onScreenshot!();
    } catch (_) {
      if (mounted) widget.onError();
    } finally {
      if (mounted) capturing.value = false;
    }
  }

  Widget _button(
    String label,
    IconData icon,
    VoidCallback? action, {
    bool active = false,
  }) => IconButton(
    tooltip: label,
    color: active ? AppTheme.dark.colors.primary : Colors.white,
    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
    onPressed: action,
    icon: Icon(icon, size: 24),
  );

  List<PlayerSettingChoice> _choices() {
    final state = widget.player.state;
    return switch (panel!) {
      _Panel.queue => [
        for (var i = 0; i < widget.session!.files.length; i++)
          (
            label: widget.session!.files[i].name,
            selected: widget.session!.index == i,
            onTap: () => unawaited(_apply(() => widget.session!.select(i))),
          ),
      ],
      _Panel.repeat => [
        for (final mode in LocalRepeatMode.values)
          (
            label: switch (mode) {
              LocalRepeatMode.sequential => '顺序播放 · 播完列表停止',
              LocalRepeatMode.single => '单曲循环',
              LocalRepeatMode.loop => '列表循环',
            },
            selected: widget.session!.repeat == mode,
            onTap: () => _closeWithRepeat(mode),
          ),
      ],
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

  void _closeWithRepeat(LocalRepeatMode mode) {
    widget.session!.setRepeat(mode);
    _close();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => _controls(context, bounds.maxWidth < 560),
  );

  Widget _controls(BuildContext context, bool compact) {
    final bottomHeight = compact ? 104.0 : 56.0;
    final accent = AppTheme.dark.colors.primary;
    final fullscreen = isFullscreen(context);
    final session = widget.session;
    final locked = session?.locked == true;
    final playbackButtons = <Widget>[
      if (session != null)
        ListenableBuilder(
          listenable: session,
          builder: (_, _) => _button(
            '上一集',
            FLucideIcons.skipBack,
            session.canPrevious && !session.loading
                ? () => unawaited(session.previous())
                : null,
          ),
        ),
      const Tooltip(
        message: '播放或暂停',
        child: SizedBox(
          width: 48,
          height: 48,
          child: MaterialPlayOrPauseButton(iconSize: 28),
        ),
      ),
      if (session != null)
        ListenableBuilder(
          listenable: session,
          builder: (_, _) => _button(
            '下一集',
            FLucideIcons.skipForward,
            session.canNext && !session.loading
                ? () => unawaited(session.next())
                : null,
          ),
        ),
    ];
    final settingsButtons = <Widget>[
      if (session != null)
        ListenableBuilder(
          listenable: session,
          builder: (_, _) => _button(
            switch (session.repeat) {
              LocalRepeatMode.sequential => '顺序播放',
              LocalRepeatMode.single => '单曲循环',
              LocalRepeatMode.loop => '列表循环',
            },
            session.repeat == LocalRepeatMode.single
                ? FLucideIcons.repeat1
                : FLucideIcons.repeat,
            () => setState(() => panel = _Panel.repeat),
            active: session.repeat != LocalRepeatMode.sequential,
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
    ];
    final controls =
        (fullscreen
                ? kDefaultMaterialVideoControlsThemeDataFullscreen
                : kDefaultMaterialVideoControlsThemeData)
            .copyWith(
              visibleOnMount: true,
              brightnessGesture: true,
              volumeGesture: widget.readVolume != null,
              seekGesture: true,
              seekOnDoubleTap: false,
              seekOnDoubleTapEnabledWhileControlsVisible: false,
              gesturesEnabledWhileControlsVisible: true,
              speedUpOnLongPress: true,
              speedUpFactor: 2.0,
              backdropColor: Colors.black.withValues(alpha: .5),
              buttonBarHeight: 56,
              topButtonBarMargin: const EdgeInsets.symmetric(horizontal: 8),
              bottomButtonBarMargin: const EdgeInsets.fromLTRB(16, 0, 8, 16),
              seekBarMargin: EdgeInsets.fromLTRB(16, 0, 16, bottomHeight + 16),
              seekBarContainerHeight: 48,
              seekBarAlignment: Alignment.center,
              seekBarPositionColor: accent,
              seekBarThumbColor: accent,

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
                  child: ListenableBuilder(
                    listenable: session ?? capturing,
                    builder: (_, _) => Text(
                      session?.current?.name ?? widget.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        shadows: [Shadow(color: Colors.black, blurRadius: 4)],
                      ),
                    ),
                  ),
                ),
                if (session != null) ...[
                  ListenableBuilder(
                    listenable: session,
                    builder: (_, _) => _button(
                      session.background ? '关闭后台播放' : '开启后台播放',
                      FLucideIcons.headphones,
                      session.loading
                          ? null
                          : () => unawaited(
                              session.setBackground(!session.background),
                            ),
                      active: session.background,
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: capturing,
                    builder: (_, busy, _) => _button(
                      busy ? '正在截图' : '截取当前画面',
                      FLucideIcons.camera,
                      busy ? null : () => unawaited(_capture()),
                    ),
                  ),
                  _button(
                    '锁定操作',
                    FLucideIcons.lockKeyhole,
                    () => session.setLocked(true),
                  ),
                  _button(
                    '播放列表',
                    FLucideIcons.listVideo,
                    () => setState(() => panel = _Panel.queue),
                  ),
                ],
              ],
              primaryButtonBar: const [],
              bottomButtonBar: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (compact) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: settingsButtons,
                        ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        children: [
                          ...playbackButtons,
                          const SizedBox(width: 8),
                          const Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: MaterialPositionIndicator(
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  shadows: [
                                    Shadow(color: Colors.black, blurRadius: 4),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (!compact) ...settingsButtons,
                          SizedBox(
                            width: 48,
                            height: 48,
                            child: Tooltip(
                              message: fullscreen ? '退出全屏' : '全屏',
                              child: const MaterialFullscreenButton(),
                            ),
                          ),
                        ],
                      ),
                    ],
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
                excluding: panel != null || locked,
                child: IgnorePointer(
                  ignoring: panel != null || locked,
                  child: Opacity(
                    opacity: locked ? 0 : 1,
                    child: MaterialVideoControlsTheme(
                      normal: controls,
                      fullscreen: controls,
                      child: LocalPlayerSurface(
                        player: widget.player,
                        theme: controls,
                        bottomButtonBarHeight: bottomHeight,
                        readVolume: widget.readVolume,
                        writeVolume: widget.writeVolume,
                        onError: widget.onError,
                        onVisibilityChanged: (visible) =>
                            widget.video.setSubtitleViewPadding(
                              widget
                                      .video
                                      .widget
                                      .subtitleViewConfiguration
                                      .padding +
                                  EdgeInsets.only(
                                    bottom: visible
                                        ? bottomHeight +
                                              controls
                                                  .bottomButtonBarMargin
                                                  .vertical
                                        : 0,
                                  ),
                            ),
                      ),
                    ),
                  ),
                ),
              ),
              if (locked)
                Positioned.fill(
                  child: PopScope(
                    canPop: false,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      child: SafeArea(
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: _button(
                              '解锁操作',
                              FLucideIcons.lockKeyholeOpen,
                              () => session!.setLocked(false),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (panel != null && !locked)
                PlayerSettingsOverlay(
                  title: switch (panel!) {
                    _Panel.speed => '播放倍速',
                    _Panel.audio => '音轨',
                    _Panel.subtitle => '字幕',
                    _Panel.queue => '播放列表 · ${session!.files.length} 个文件',
                    _Panel.repeat => '循环方式',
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
