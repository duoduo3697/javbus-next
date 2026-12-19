import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// One draft, one scroll area and one set of actions for a filtering task.
/// Search moves beside actions when a landscape keyboard leaves little height.
class FilterPanel extends StatelessWidget {
  const FilterPanel({
    super.key,
    required this.body,
    required this.onReset,
    required this.onApply,
    this.search,
    this.onRefresh,
    this.busy = false,
  });
  final Widget Function(bool compact) body;
  final Widget? search;
  final VoidCallback? onReset, onApply;
  final bool busy;
  final Future<void> Function()? onRefresh;
  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final height = MediaQuery.sizeOf(context).height - keyboard;
    final compact = height < 260;
    final scroll = SingleChildScrollView(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      child: body(compact),
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, keyboard + (compact ? 0 : 12)),
        child: SizedBox(
          height: height * .82,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!compact)
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '筛选',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭筛选',
                      onPressed: busy ? null : () => Navigator.pop(context),
                      icon: const Icon(FLucideIcons.x),
                    ),
                  ],
                ),
              Expanded(
                child: onRefresh == null
                    ? scroll
                    : RefreshIndicator(onRefresh: onRefresh!, child: scroll),
              ),
              SizedBox(height: compact ? 0 : 12),
              Row(
                children: [
                  if (compact && search != null) ...[
                    Expanded(child: search!),
                    const SizedBox(width: 8),
                  ],
                  FButton(
                    variant: .ghost,
                    onPress: busy ? null : onReset,
                    child: const Text('重置'),
                  ),
                  const SizedBox(width: 12),
                  if (compact && search != null)
                    FButton(
                      onPress: busy ? null : onApply,
                      child: Text(busy ? '应用中…' : '应用'),
                    )
                  else
                    Expanded(
                      child: FButton(
                        onPress: busy ? null : onApply,
                        child: Text(busy ? '应用中…' : '应用'),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
