import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/filter_summary.dart';
import '../profile/profile_repository.dart';
import 'maker_follow_widgets.dart';
import 'maker_follows.dart';

class LibraryFilterButton extends ConsumerWidget {
  const LibraryFilterButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signed =
        ref.watch(profileProvider).asData?.value.sessionValid == true;
    final selected = signed
        ? ref.watch(makerFollowsProvider).asData?.value.selected
        : null;
    final count =
        (ref.watch(movieRangeProvider) == MovieRange.magnet ? 1 : 0) +
        (selected == null ? 0 : 1);
    return IconButton(
      tooltip: count == 0 ? '筛选影片' : '筛选影片，已启用$count项',
      onPressed: () => showLibraryFilters(context),
      icon: Semantics(
        label: '筛选影片',
        value: '$count 项条件',
        child: ExcludeSemantics(
          child: Badge(
            backgroundColor: context.theme.colors.primary,
            textColor: context.theme.colors.primaryForeground,
            isLabelVisible: count > 0,
            label: Text('$count'),
            child: Icon(
              FLucideIcons.slidersHorizontal,
              size: 22,
              color: count > 0 ? context.theme.colors.primary : null,
            ),
          ),
        ),
      ),
    );
  }
}

enum LibraryFilterSection { range, maker, series }

Future<void> showLibraryFilters(
  BuildContext context, {
  LibraryFilterSection? section,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  backgroundColor: context.theme.colors.background,
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (_) => _LibraryFilters(section: section),
);

class LibraryFilterSummary extends ConsumerWidget {
  const LibraryFilterSummary({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(makerFollowsProvider).asData?.value;
    final signed =
        ref.watch(profileProvider).asData?.value.sessionValid == true;
    final selected = signed ? state?.selected : null;
    final range = ref.watch(movieRangeProvider);
    final series = selected?.startsWith('javbus:series:') == true;
    return FilterSummary(
      conditions: [
        if (range == MovieRange.magnet)
          (
            label: '已有磁力',
            onPressed: () => showLibraryFilters(
              context,
              section: LibraryFilterSection.range,
            ),
          ),
        if (selected != null)
          (
            label:
                '${series ? '系列' : '制作商'}：${state?.entries[selected]?.displayName ?? '收藏已变化'}',
            onPressed: () => showLibraryFilters(
              context,
              section: series
                  ? LibraryFilterSection.series
                  : LibraryFilterSection.maker,
            ),
          ),
      ],
      onReset: () async {
        try {
          await ref
              .read(movieRangeProvider.notifier)
              .select(
                MovieRange.all,
                beforePublish: signed
                    ? () => ref.read(makerFollowsProvider.notifier).select(null)
                    : null,
              );
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('筛选未保存，请重试')));
          }
        }
      },
    );
  }
}

class _LibraryFilters extends ConsumerStatefulWidget {
  const _LibraryFilters({this.section});
  final LibraryFilterSection? section;
  @override
  ConsumerState<_LibraryFilters> createState() => _LibraryFiltersState();
}

class _LibraryFiltersState extends ConsumerState<_LibraryFilters> {
  late MovieRange range;
  String? selected;
  late final String? owner;
  bool applying = false;
  final sections = {
    for (final s in LibraryFilterSection.values) s: GlobalKey(),
  };
  @override
  void initState() {
    super.initState();
    range = ref.read(movieRangeProvider);
    final profile = ref.read(profileProvider).asData?.value;
    owner = profile?.owner;
    selected = profile?.sessionValid == true
        ? ref.read(makerFollowsProvider).asData?.value.selected
        : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = sections[widget.section]?.currentContext;
      if (mounted && target != null) {
        Scrollable.ensureVisible(target, alignment: .05);
      }
    });
  }

  Future<void> apply() async {
    setState(() => applying = true);
    try {
      final profile = ref.read(profileProvider).asData?.value;
      if (owner != profile?.owner) throw const CatalogFailure('账号已改变，请重新打开筛选');
      await ref
          .read(movieRangeProvider.notifier)
          .select(
            range,
            beforePublish: profile?.sessionValid == true
                ? () => ref.read(makerFollowsProvider.notifier).select(selected)
                : null,
          );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is CatalogFailure ? error.message : '筛选未保存，请重试',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider).asData?.value;
    final keyboard = ModalRoute.of(context)?.isCurrent == true
        ? MediaQuery.viewInsetsOf(context).bottom
        : 0.0;
    final available = profile?.sessionValid == true && profile?.owner == owner;
    Widget source(bool series) => KeyedSubtree(
      key:
          sections[series
              ? LibraryFilterSection.series
              : LibraryFilterSection.maker],
      child: available
          ? MakerPicker(
              series: series,
              selected: selected,
              embedded: true,
              enabled: !applying,
              onSelected: (id) => setState(() {
                if (id != null ||
                    selected?.startsWith(
                          series ? 'javbus:series:' : 'javbus:studio:',
                        ) ==
                        true) {
                  selected = id;
                }
              }),
            )
          : ListTile(
              title: Text('收藏的${series ? '系列' : '制作商'}'),
              subtitle: const Text('登录后可选择'),
            ),
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 12 + keyboard),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height - keyboard) * .85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '筛选影片',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭筛选面板',
                    onPressed: applying ? null : () => Navigator.pop(context),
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
                      Text(
                        '影片范围',
                        key: sections[LibraryFilterSection.range],
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final value in MovieRange.values)
                            ContentTag(
                              label: value == MovieRange.all ? '全部影片' : '已有磁力',
                              selected: range == value,
                              onPressed: applying
                                  ? null
                                  : () => setState(() => range = value),
                            ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Text(
                        '制作商与系列二选一，不选则显示全部',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                      source(false),
                      Divider(color: context.theme.colors.border, height: 1),
                      source(true),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  FButton(
                    variant: .outline,
                    onPress: applying
                        ? null
                        : () => setState(() {
                            range = MovieRange.all;
                            selected = null;
                          }),
                    child: const Text('重置'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FButton(
                      onPress: applying ? null : apply,
                      child: Text(applying ? '应用中…' : '应用筛选'),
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
