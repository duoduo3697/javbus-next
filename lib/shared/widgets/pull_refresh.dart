import 'package:material_ui/material_ui.dart';

/// Limits suppression to the list that owns the active pull gesture.
/// Initial loads, pagination and explicit retries keep their normal indicator.
class PullRefresh extends StatefulWidget {
  const PullRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.enabled = true,
  });
  final bool enabled;
  final Future<void> Function() onRefresh;
  final Widget child;
  @override
  State<PullRefresh> createState() => _PullRefreshState();
}

class _PullRefreshState extends State<PullRefresh> {
  bool active = false;

  Future<void> refresh() async {
    if (active) return;
    setState(() => active = true);
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) setState(() => active = false);
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: refresh,
    notificationPredicate: (notification) =>
        widget.enabled && defaultScrollNotificationPredicate(notification),
    child: _RefreshScope(active: active, child: widget.child),
  );
}

class _RefreshScope extends InheritedWidget {
  const _RefreshScope({required this.active, required super.child});
  final bool active;
  @override
  bool updateShouldNotify(_RefreshScope oldWidget) =>
      active != oldWidget.active;
}

class ListProgress extends StatelessWidget {
  const ListProgress({super.key, this.strokeWidth = 4}) : linear = false;
  const ListProgress.linear({super.key}) : linear = true, strokeWidth = 4;
  final bool linear;
  final double strokeWidth;
  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<_RefreshScope>()?.active ==
        true) {
      return const SizedBox.shrink();
    }
    return linear
        ? const LinearProgressIndicator()
        : CircularProgressIndicator(strokeWidth: strokeWidth);
  }
}

/// A terminal list has no permanent footer. Only a finger pulling beyond
/// the bottom can reveal the message, never a fling or programmatic scroll.
class EndOfListHint extends StatefulWidget {
  const EndOfListHint({super.key, required this.message, required this.child});
  final String? message;
  final Widget child;
  @override
  State<EndOfListHint> createState() => _EndOfListHintState();
}

class _EndOfListHintState extends State<EndOfListHint> {
  bool visible = false;

  @override
  void didUpdateWidget(EndOfListHint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message) visible = false;
  }

  void show(bool next) {
    if (visible != next) setState(() => visible = next);
  }

  bool onScroll(ScrollNotification event) {
    final m = event.metrics;
    if (widget.message == null ||
        event.depth != 0 ||
        m.axisDirection != AxisDirection.down) {
      return false;
    }
    if (event is OverscrollNotification) {
      show(
        event.dragDetails != null && event.overscroll > 0 && m.extentAfter == 0,
      );
    } else if (event is ScrollUpdateNotification) {
      // BouncingScrollPhysics reports the excess as a scroll update.
      show(event.dragDetails != null && m.pixels > m.maxScrollExtent);
    } else if (event is ScrollEndNotification ||
        event is ScrollStartNotification) {
      show(false);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final height = 20 + MediaQuery.textScalerOf(context).scale(16);
    return Listener(
      onPointerUp: (_) => show(false),
      onPointerCancel: (_) => show(false),
      child: NotificationListener<ScrollNotification>(
        onNotification: onScroll,
        child: ClipRect(
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Transform.translate(
                offset: Offset(0, visible ? -height : 0),
                transformHitTests: false,
                child: widget.child,
              ),
              if (visible)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  height: height,
                  child: IgnorePointer(
                    child: Center(
                      child: Text(
                        widget.message!,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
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
}
