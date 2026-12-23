import 'package:material_ui/material_ui.dart';

/// Limits suppression to the list that owns the active pull gesture.
/// Initial loads, pagination and explicit retries keep their normal indicator.
class PullRefresh extends StatefulWidget {
  const PullRefresh({super.key, required this.onRefresh, required this.child});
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
