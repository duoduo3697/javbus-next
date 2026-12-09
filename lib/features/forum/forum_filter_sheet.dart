import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';
import '../../shared/widgets/content_tag.dart';

enum ForumFilterSection { category, order, activity, digest, topic }

Future<ForumPreference?> chooseForumFilters(
  BuildContext context,
  ForumBoard board,
  ForumPreference initial, {
  ForumFilterSection? section,
}) => showModalBottomSheet<ForumPreference>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  backgroundColor: context.theme.colors.background,
  constraints: const BoxConstraints(maxWidth: 560),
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
  final sections = {for (final s in ForumFilterSection.values) s: GlobalKey()};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = sections[widget.section]?.currentContext;
      if (mounted && target != null) {
        Scrollable.ensureVisible(target, alignment: .05);
      }
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '筛选帖子',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: '关闭筛选面板',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(FLucideIcons.x),
                ),
              ],
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 16),
                    if (widget.board.filters.isNotEmpty) ...[
                      Text(
                        widget.board == ForumBoard.help ? '状态' : '分类',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        key: sections[ForumFilterSection.category],
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          ContentTag(
                            label: widget.board == ForumBoard.help
                                ? '全部状态'
                                : '全部分类',
                            selected: filter == null,
                            onPressed: () => setState(() => filter = null),
                          ),
                          for (final value in widget.board.filters)
                            ContentTag(
                              label: value,
                              selected: filter == value,
                              onPressed: () => setState(() => filter = value),
                            ),
                        ],
                      ),
                      const SizedBox(height: 20),
                    ],
                    Text(
                      '排序',
                      key: sections[ForumFilterSection.order],
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final value in ForumOrder.values)
                          ContentTag(
                            label: value.label,
                            selected: order == value,
                            onPressed: () => setState(() => order = value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text(
                      '活跃时间',
                      key: sections[ForumFilterSection.activity],
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '按最近发表或回复时间筛选',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final value in ForumActivity.values)
                          ContentTag(
                            label: value.label,
                            selected: activity == value,
                            onPressed: () => setState(() => activity = value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Divider(color: context.theme.colors.border, height: 1),
                    SwitchListTile.adaptive(
                      key: sections[ForumFilterSection.digest],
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
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      value: digest,
                      onChanged: (value) => setState(() => digest = value),
                    ),
                    Divider(color: context.theme.colors.border, height: 1),
                    const SizedBox(height: 20),
                    Text(
                      '主题类型',
                      key: sections[ForumFilterSection.topic],
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ContentTag(
                          label: '全部',
                          selected: !polls,
                          onPressed: () => setState(() => polls = false),
                        ),
                        ContentTag(
                          label: '投票',
                          selected: polls,
                          onPressed: () => setState(() => polls = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            Divider(color: context.theme.colors.border, height: 1),
            const SizedBox(height: 12),
            Row(
              children: [
                FButton(
                  variant: .outline,
                  onPress: () => setState(() {
                    filter = null;
                    order = ForumOrder.published;
                    activity = ForumActivity.all;
                    digest = false;
                    polls = false;
                  }),
                  child: const Text('重置'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FButton(
                    onPress: () => Navigator.pop(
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
                    child: const Text('应用筛选'),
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
