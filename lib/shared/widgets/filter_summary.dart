import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// A horizontal gesture stays inside this strip, away from the page tabs.
class FilterSummary extends StatefulWidget {
  const FilterSummary({
    super.key,
    required this.conditions,
    required this.onReset,
    this.showReset = true,
    this.onEdit,
  });
  final List<({String label, VoidCallback onPressed})> conditions;
  final VoidCallback onReset;
  final bool showReset;
  final VoidCallback? onEdit;
  @override
  State<FilterSummary> createState() => _FilterSummaryState();
}

class _FilterSummaryState extends State<FilterSummary> {
  final scroll = ScrollController();
  bool more = false;
  void updateFade(ScrollMetrics metrics) {
    final next = metrics.extentAfter > 1;
    if (more != next) setState(() => more = next);
  }

  @override
  void initState() {
    super.initState();
    scroll.addListener(() => updateFade(scroll.position));
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.conditions.isEmpty) return const SizedBox.shrink();
    final labels = <String>{};
    final unique = widget.conditions.where((c) => labels.add(c.label)).toList();
    final conditions = widget.onEdit == null
        ? unique
        : [
            (
              label: unique.map((c) => c.label).join(' · '),
              onPressed: widget.onEdit!,
            ),
          ];
    final color = context.theme.colors.mutedForeground;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (notification) {
                updateFade(notification.metrics);
                return false;
              },
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  stops: [0, .94, 1],
                  colors: [
                    Colors.white,
                    Colors.white,
                    more ? Colors.transparent : Colors.white,
                  ],
                ).createShader(bounds),
                child: SingleChildScrollView(
                  controller: scroll,
                  scrollDirection: Axis.horizontal,
                  physics: const ClampingScrollPhysics(),
                  child: Row(
                    children: [
                      for (final condition in conditions)
                        TextButton(
                          onPressed: condition.onPressed,
                          style: TextButton.styleFrom(
                            foregroundColor: color,
                            minimumSize: const Size(48, 48),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                condition.label,
                                maxLines: 1,
                                softWrap: false,
                              ),
                              const SizedBox(width: 4),
                              const Icon(FLucideIcons.chevronDown, size: 14),
                            ],
                          ),
                        ),
                      const SizedBox(width: 12),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (widget.showReset) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: widget.onReset,
              style: TextButton.styleFrom(
                foregroundColor: color,
                minimumSize: const Size(48, 48),
              ),
              child: const Text('重置'),
            ),
          ],
        ],
      ),
    );
  }
}
