import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';
import '../../shared/widgets/filter_panel.dart';

enum ForumFilterSection { category, order, activity, digest, topic }

Future<ForumPreference?> chooseForumFilters(
  BuildContext context,
  ForumBoard board,
  ForumPreference initial, {
  ForumFilterSection? section,
}) => showFilterPanel<ForumPreference>(
  context,
  builder: (_) =>
      _ForumFilters(board: board, initial: initial, section: section),
);

class _ForumFilters extends StatefulWidget {
  const _ForumFilters({
    required this.board,
    required this.initial,
    this.section,
  });
  final ForumBoard board;
  final ForumPreference initial;
  final ForumFilterSection? section;
  @override
  State<_ForumFilters> createState() => _ForumFiltersState();
}

class _ForumFiltersState extends State<_ForumFilters> {
  late String? filter = widget.initial.filter;
  late ForumOrder order = widget.initial.order;
  late ForumActivity activity = widget.initial.activity;
  late bool digest = widget.initial.digestOnly,
      polls = widget.initial.pollsOnly;
  @override
  Widget build(BuildContext context) => FilterPanel(
    initialGroup: widget.section,
    onReset: () => setState(() {
      filter = null;
      order = ForumOrder.published;
      activity = ForumActivity.all;
      digest = false;
      polls = false;
    }),
    onApply: () => Navigator.pop(
      context,
      widget.initial.copyWith(
        filter: filter,
        clearFilter: filter == null,
        order: order,
        activity: activity,
        digestOnly: digest,
        pollsOnly: polls,
      ),
    ),
    groups: [
      if (widget.board.filters.isNotEmpty)
        FilterGroup(
          id: ForumFilterSection.category,
          title: widget.board == ForumBoard.help ? '状态' : '分类',
          fullWidth: widget.board.filters.length + 1 > 6,
          child: FilterChoices<String?>(
            value: filter,
            options: [
              (null, widget.board == ForumBoard.help ? '全部状态' : '全部分类'),
              for (final v in widget.board.filters) (v, v),
            ],
            onChanged: (v) => setState(() => filter = v),
          ),
        ),
      FilterGroup(
        id: ForumFilterSection.order,
        title: '排序',
        child: FilterChoices(
          value: order,
          options: [for (final v in ForumOrder.values) (v, v.label)],
          onChanged: (v) => setState(() => order = v),
        ),
      ),
      FilterGroup(
        id: ForumFilterSection.activity,
        title: '活跃时间',
        child: FilterChoices(
          value: activity,
          options: [for (final v in ForumActivity.values) (v, v.label)],
          onChanged: (v) => setState(() => activity = v),
        ),
      ),
      FilterGroup(
        id: ForumFilterSection.digest,
        child: SwitchListTile.adaptive(
          activeTrackColor: context.theme.colors.primary,
          activeThumbColor: context.theme.colors.primaryForeground,
          inactiveTrackColor: context.theme.colors.muted,
          inactiveThumbColor: context.theme.colors.mutedForeground,
          trackOutlineColor: WidgetStatePropertyAll(
            context.theme.colors.border,
          ),
          contentPadding: EdgeInsets.zero,
          title: const Text(
            '仅看精华',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          value: digest,
          onChanged: (value) => setState(() => digest = value),
        ),
      ),
      FilterGroup(
        id: ForumFilterSection.topic,
        title: '主题',
        child: FilterChoices(
          value: polls,
          options: const [(false, '全部'), (true, '投票')],
          onChanged: (v) => setState(() => polls = v),
        ),
      ),
    ],
  );
}
