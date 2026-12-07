import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// A list-local action: it never refreshes data or scrolls a neighboring pane.
class ScrollToTop extends StatefulWidget {
  const ScrollToTop({super.key, required this.child});
  final Widget child;
  @override
  State<ScrollToTop> createState() => _ScrollToTopState();
}

class _ScrollToTopState extends State<ScrollToTop> {
  ScrollableState? scrollable;
  bool visible = false, returning = false;

  void observe(ScrollMetrics metrics, BuildContext? source, int depth) {
    if (depth != 0 || metrics.axis != Axis.vertical || source == null) return;
    scrollable = Scrollable.maybeOf(source);
    final show =
        metrics.viewportDimension > 0 &&
        metrics.extentBefore > metrics.viewportDimension * 2;
    if (show != visible) setState(() => visible = show);
  }

  Future<void> returnToTop() async {
    final target = scrollable;
    if (returning || target == null || !target.mounted) return;
    setState(() => returning = true);
    try {
      final position = target.position;
      final nested = context.findAncestorStateOfType<NestedScrollViewState>();
      if (nested != null) {
        // Nested animate/jump also moves inactive tabs; update only this body and header.
        final header = nested.outerController.position;
        final hold = position.hold(() {});
        position.setPixels(position.minScrollExtent);
        header.setPixels(header.minScrollExtent);
        hold.cancel();
        if (mounted) setState(() => visible = false);
      } else if (MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(position.minScrollExtent);
      } else {
        await position.animateTo(
          position.minScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    } finally {
      if (mounted) setState(() => returning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        observe(n.metrics, n.context, n.depth);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          observe(n.metrics, n.context, n.depth);
          return false;
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (visible && MediaQuery.viewInsetsOf(context).bottom == 0)
              Positioned(
                right: 16,
                bottom: 16,
                child: SafeArea(
                  top: false,
                  left: false,
                  child: Material(
                    color: colors.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: colors.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox.square(
                      dimension: 48,
                      child: IconButton(
                        tooltip: '回到顶部',
                        onPressed: returning ? null : returnToTop,
                        icon: Icon(
                          FLucideIcons.arrowUpToLine,
                          size: 20,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
