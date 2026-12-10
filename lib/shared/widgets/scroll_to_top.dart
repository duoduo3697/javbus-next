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
    // The page surface owns placement; inner lists still emit their notifications.
    if (context.findAncestorStateOfType<_ScrollToTopState>() != null) {
      return widget.child;
    }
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
                  child: ScrollToTopButton(
                    onPressed: returning ? null : returnToTop,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ScrollToTopButton extends StatelessWidget {
  const ScrollToTopButton({
    super.key,
    required this.onPressed,
    this.tooltip = '回到顶部',
    this.loading = false,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Material(
      color: Colors.transparent,
      child: SizedBox.square(
        dimension: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Ink(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.border),
              ),
            ),
            Positioned.fill(
              child: IconButton(
                tooltip: tooltip,
                onPressed: loading ? null : onPressed,
                icon: loading
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        FLucideIcons.arrowUpToLine,
                        size: 18,
                        color: colors.mutedForeground,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
