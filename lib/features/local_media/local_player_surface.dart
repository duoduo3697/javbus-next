import 'dart:async';

// media-kit exposes its controls through Flutter's legacy Material library.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Reuses official buttons and seek bar, with one owner for video gestures.
class LocalPlayerSurface extends StatefulWidget {
  const LocalPlayerSurface({
    super.key,
    required this.player,
    required this.theme,
    required this.bottomButtonBarHeight,
    required this.readVolume,
    required this.writeVolume,
    required this.onError,
    required this.onVisibilityChanged,
  });
  final Player player;
  final MaterialVideoControlsThemeData theme;
  final double bottomButtonBarHeight;
  final Future<double> Function()? readVolume;
  final Future<double> Function(double) writeVolume;
  final VoidCallback onError;
  final ValueChanged<bool> onVisibilityChanged;
  @override
  State<LocalPlayerSurface> createState() => _LocalPlayerSurfaceState();
}

class _LocalPlayerSurfaceState extends State<LocalPlayerSurface> {
  bool visible = true;
  Timer? hideTimer, indicatorTimer;
  String? indicator;
  late double brightness = widget.theme.initialBrightness ?? .5;
  double volume = 0, verticalDelta = 0, horizontalDelta = 0;
  Future<double?>? volumeStart;
  StreamSubscription<bool>? bufferingSubscription;
  late bool buffering = widget.player.state.buffering;
  Future<void> volumeWrites = Future.value();
  bool left = false;
  Duration seekStart = Duration.zero;
  double? savedRate;
  @override
  void initState() {
    super.initState();
    _autoHide();
    bufferingSubscription = widget.player.stream.buffering.listen((value) {
      if (mounted) setState(() => buffering = value);
    });
  }

  void _autoHide() {
    hideTimer?.cancel();
    hideTimer = Timer(widget.theme.controlsHoverDuration, () {
      if (mounted) {
        setState(() => visible = false);
        widget.onVisibilityChanged(false);
      }
    });
  }

  void _show(String text) {
    if (!mounted) return;
    indicatorTimer?.cancel();
    setState(() => indicator = text);
    indicatorTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => indicator = null);
    });
  }

  Future<void> _perform(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) widget.onError();
    }
  }

  void _verticalStart(DragStartDetails details, double width) {
    left = details.localPosition.dx < width / 2;
    verticalDelta = 0;
    if (!left && widget.readVolume == null) _show('请使用设备音量键调整系统音量');
    // Read afresh for each gesture, including changes from hardware buttons.
    volumeStart = left || widget.readVolume == null
        ? null
        : volumeWrites.then((_) async {
            try {
              return await widget.readVolume!();
            } catch (_) {
              if (mounted) widget.onError();
              return null;
            }
          });
  }

  void _verticalUpdate(DragUpdateDetails details) {
    final change = -details.delta.dy / 100;
    if (left) {
      brightness = (brightness + change).clamp(0.0, 1.0);
      widget.theme.onBrightnessChanged?.call(brightness);
      _show('亮度 ${(brightness * 100).round()}%');
    } else if (volumeStart != null) {
      verticalDelta += change;
      final delta = verticalDelta;
      final start = volumeStart!;
      volumeWrites = volumeWrites.then(
        (_) => _perform(() async {
          final initial = await start;
          if (!mounted || initial == null) return;
          final target = (initial + delta).clamp(0.0, 1.0);
          volume = await widget.writeVolume(target);
          _show('音量 ${(volume * 100).round()}%');
        }),
      );
    }
  }

  Duration get seekTarget => Duration(
    milliseconds:
        (seekStart.inMilliseconds +
                horizontalDelta /
                    1000 *
                    widget.player.state.duration.inMilliseconds)
            .round()
            .clamp(0, widget.player.state.duration.inMilliseconds),
  );
  void _restoreRate() {
    final rate = savedRate;
    savedRate = null;
    if (rate != null) unawaited(_perform(() => widget.player.setRate(rate)));
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    indicatorTimer?.cancel();
    _restoreRate();
    unawaited(bufferingSubscription?.cancel());
    widget.onVisibilityChanged(false);
    widget.theme.onBrightnessReset?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return LayoutBuilder(
      builder: (context, bounds) => Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() => visible = !visible);
              widget.onVisibilityChanged(visible);
              if (visible) _autoHide();
            },
            onDoubleTap: () => unawaited(_perform(widget.player.playOrPause)),
            onVerticalDragStart: (details) =>
                _verticalStart(details, bounds.maxWidth),
            onVerticalDragUpdate: _verticalUpdate,
            onHorizontalDragStart: (_) {
              seekStart = widget.player.state.position;
              horizontalDelta = 0;
            },
            onHorizontalDragUpdate: (details) {
              horizontalDelta += details.delta.dx;
              _show('定位 ${seekTarget.inSeconds} 秒');
            },
            onHorizontalDragEnd: (_) =>
                unawaited(_perform(() => widget.player.seek(seekTarget))),
            onLongPressStart: (_) {
              savedRate = widget.player.state.rate;
              unawaited(
                _perform(() => widget.player.setRate(theme.speedUpFactor)),
              );
              _show('${theme.speedUpFactor}×');
            },
            onLongPressEnd: (_) => _restoreRate(),
            onLongPressCancel: _restoreRate,
            child: const SizedBox.expand(),
          ),
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: theme.controlsTransitionDuration,
              child: ColoredBox(
                color: theme.backdropColor ?? const Color(0x80000000),
              ),
            ),
          ),
          ExcludeSemantics(
            excluding: !visible,
            child: IgnorePointer(
              ignoring: !visible,
              child: Listener(
                onPointerDown: (_) => _autoHide(),
                child: AnimatedOpacity(
                  opacity: visible ? 1 : 0,
                  duration: theme.controlsTransitionDuration,
                  child: Stack(
                    children: [
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: Container(
                          height: theme.buttonBarHeight,
                          margin: theme.topButtonBarMargin,
                          child: Row(children: theme.topButtonBar),
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: MaterialSeekBar(
                          onSeekStart: () => hideTimer?.cancel(),
                          onSeekEnd: _autoHide,
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: Container(
                          height: widget.bottomButtonBarHeight,
                          margin: theme.bottomButtonBarMargin,
                          child: Row(children: theme.bottomButtonBar),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (buffering)
            const IgnorePointer(
              child: Center(child: CircularProgressIndicator()),
            ),
          if (indicator != null)
            IgnorePointer(
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 80),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0x99000000),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        indicator!,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
