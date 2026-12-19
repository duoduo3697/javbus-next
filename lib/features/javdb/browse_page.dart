import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/filter_summary.dart';
import 'browse_filter.dart';
import 'browse_state.dart';
import '../library/genre_picker.dart';
import '../../shared/widgets/filter_panel.dart';
export 'browse_state.dart';
import 'supplement_state.dart';

class BrowseFilterButton extends ConsumerWidget {
  const BrowseFilterButton({super.key, required this.zone});
  final int zone;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(browseFilterProvider(zone));
    final count = filter.conditions.length;
    return IconButton(
      tooltip: '筛选${filter.title}',
      onPressed: () => showBrowseFilters(context, zone),
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text('$count'),
        backgroundColor: context.theme.colors.primary,
        textColor: context.theme.colors.primaryForeground,
        child: Icon(
          FLucideIcons.slidersHorizontal,
          color: count > 0 ? context.theme.colors.primary : null,
        ),
      ),
    );
  }
}

class SupplementBrowseFeed extends ConsumerWidget {
  const SupplementBrowseFeed({super.key, required this.zone});
  final int zone;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(supplementAvailableProvider)) return const SizedBox.shrink();
    ref.watch(supplementStatusProvider);
    final session = ref.read(supplementSessionProvider)!;
    final filter = ref.watch(browseFilterProvider(zone));
    return ContentFeed(
      key: ValueKey((session.owner, session.revision, filter.key)),
      query: FeedQuery(ContentKind.movie, filter: filter.key),
      fixedMovieRange: MovieRange.all,
      groupMoviesByDate:
          filter.sort == BrowseSort.release || filter.sort == BrowseSort.oldest,
      movieControls: FilterSummary(
        onEdit: () => showBrowseFilters(context, zone),
        conditions: [
          for (final label in filter.conditions)
            (label: label, onPressed: () => showBrowseFilters(context, zone)),
        ],
        onReset: () async {
          try {
            await ref
                .read(browseFilterProvider(zone).notifier)
                .select(BrowseFilter(zone: zone));
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('筛选未保存，请重试')));
            }
          }
        },
      ),
      emptyMessage: '当前条件下暂无影片',
    );
  }
}

Future<void> showBrowseFilters(BuildContext context, int zone) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.theme.colors.background,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _BrowseSheet(zone: zone),
    );

Future<BrowseFilter?> editBrowseFilters(
  BuildContext context,
  BrowseFilter initial, {
  required Future<void> Function(BrowseFilter) onApply,
  ActorWorkOptions? actorOptions,
}) => showModalBottomSheet<BrowseFilter>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  backgroundColor: context.theme.colors.background,
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (_) => _BrowseSheet(
    zone: initial.zone,
    initial: initial,
    onApply: onApply,
    actorOptions: actorOptions,
  ),
);

class _BrowseSheet extends ConsumerStatefulWidget {
  const _BrowseSheet({
    required this.zone,
    this.initial,
    this.onApply,
    this.actorOptions,
  });
  final ActorWorkOptions? actorOptions;
  final BrowseFilter? initial;
  final Future<void> Function(BrowseFilter)? onApply;
  final int zone;
  @override
  ConsumerState<_BrowseSheet> createState() => _BrowseSheetState();
}

class _BrowseSheetState extends ConsumerState<_BrowseSheet> {
  late BrowseFilter draft;
  late String? owner;
  late int? revision;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    draft = widget.initial ?? ref.read(browseFilterProvider(widget.zone));
    final session = ref.read(supplementSessionProvider);
    owner = session?.owner;
    revision = session?.revision;
  }

  bool get valid {
    final s = ref.read(supplementSessionProvider);
    return s?.available == true && s?.owner == owner && s?.revision == revision;
  }

  final search = TextEditingController();
  final searchKey = GlobalKey();
  String keyword = '';
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Widget searchField() => TextField(
    key: searchKey,
    controller: search,
    decoration: const InputDecoration(
      hintText: '搜索分类',
      prefixIcon: Icon(FLucideIcons.search),
    ),
    onChanged: (v) => setState(() => keyword = v),
  );
  Future<void> apply() async {
    setState(() => saving = true);
    try {
      if (!valid) throw const CatalogFailure('账号状态已变化');
      if (widget.onApply != null) {
        await widget.onApply!(draft);
      } else {
        await ref
            .read(browseFilterProvider(widget.zone).notifier)
            .select(draft);
      }
      if (mounted && valid) Navigator.pop(context, draft);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('筛选未保存，请重试')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(supplementStatusProvider);
    final metadata = draft.isActor
        ? null
        : ref.watch(browseTagsProvider(widget.zone));
    final groups = metadata?.asData?.value ?? <BrowseTagGroup>[];
    Map<String, String> items(String id) =>
        groups.where((g) => g.id == id).firstOrNull?.items ?? {};
    final years = items('year'), months = items('month');
    // The native single-work flag and category 28 are the same visible choice.
    final singleGenre = widget.actorOptions?.genres
        .where((g) => g.id == '28')
        .firstOrNull;
    final mergeSingle =
        draft.isActor &&
        widget.actorOptions?.flags.containsKey('s') == true &&
        singleGenre != null;
    return FilterPanel(
      busy: saving,
      search: searchField(),
      onReset: () => setState(() {
        draft = BrowseFilter(zone: widget.zone, entity: draft.entity);
        search.clear();
        keyword = '';
      }),
      onApply: valid ? apply : null,
      body: (compact) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (draft.isActor) ...[
                ContentTag(
                  label: '全部',
                  selected: draft.flags.isEmpty,
                  onPressed: saving
                      ? null
                      : () => setState(() => draft = draft.copyWith(flags: [])),
                ),
                for (final entry
                    in (widget.actorOptions?.flags ?? const <String, String>{})
                        .entries)
                  if (draft.allowedFlags.contains(entry.key) &&
                      !(mergeSingle && entry.key == 's'))
                    ContentTag(
                      label: entry.value,
                      selected: draft.flags.contains(entry.key),
                      onPressed: saving
                          ? null
                          : () => setState(() {
                              final flags = [...draft.flags];
                              flags.contains(entry.key)
                                  ? flags.remove(entry.key)
                                  : flags.add(entry.key);
                              draft = draft.copyWith(flags: flags);
                            }),
                    ),
              ] else ...[
                for (final magnet in [false, true])
                  ContentTag(
                    label: magnet ? '已有磁力' : '全部影片',
                    selected: draft.flags.contains('m') == magnet,
                    onPressed: saving
                        ? null
                        : () => setState(
                            () => draft = draft.copyWith(
                              flags: [
                                ...draft.flags.where((f) => f != 'm'),
                                if (magnet) 'm',
                              ],
                            ),
                          ),
                  ),
                for (final entry in BrowseFilter.flagLabels.entries)
                  if (entry.key != 'm' &&
                      draft.allowedFlags.contains(entry.key))
                    ContentTag(
                      label: entry.value,
                      selected: draft.flags.contains(entry.key),
                      onPressed: saving
                          ? null
                          : () => setState(() {
                              final flags = [...draft.flags];
                              flags.contains(entry.key)
                                  ? flags.remove(entry.key)
                                  : flags.add(entry.key);
                              draft = draft.copyWith(flags: flags);
                            }),
                    ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (draft.allowedSorts.length > 1)
                AppMenuSelect<BrowseSort>(
                  label: '排序',
                  value: draft.sort,
                  options: [
                    for (final e in BrowseFilter.sortLabels.entries)
                      if (draft.allowedSorts.contains(e.key))
                        (
                          e.key,
                          switch (e.key) {
                            BrowseSort.release => '最新发行',
                            BrowseSort.oldest => '最早发行',
                            BrowseSort.update => '磁力更新',
                            BrowseSort.score => '评分',
                            BrowseSort.hit => '热度',
                            BrowseSort.wantWatch => '想看人数',
                            BrowseSort.watched => '看过人数',
                          },
                        ),
                  ],
                  onChanged: (v) {
                    if (!saving) {
                      setState(() => draft = draft.copyWith(sort: v));
                    }
                  },
                ),
              if (draft.entity == null) ...[
                AppMenuSelect<String>(
                  label: '年份',
                  value: draft.year?.toString() ?? '',
                  options: [
                    ('', '全部年份'),
                    for (final e in years.entries) (e.key, '${e.value} 年'),
                    if (draft.year != null &&
                        !years.containsKey('${draft.year}'))
                      ('${draft.year}', '${draft.year} 年'),
                  ],
                  onChanged: (v) {
                    if (!saving) {
                      setState(
                        () => draft = draft.copyWith(
                          year: int.tryParse(v),
                          clearYear: v.isEmpty,
                        ),
                      );
                    }
                  },
                ),
                AppMenuSelect<String>(
                  label: '月份',
                  value: draft.month?.toString() ?? '',
                  options: [
                    ('', '全部月份'),
                    for (final e in months.entries) (e.key, '${e.value} 月'),
                    if (draft.month != null &&
                        !months.containsKey('${draft.month}'))
                      ('${draft.month}', '${draft.month} 月'),
                  ],
                  onChanged: (v) {
                    if (!saving) {
                      setState(
                        () => draft = draft.copyWith(
                          month: int.tryParse(v),
                          clearMonth: v.isEmpty,
                        ),
                      );
                    }
                  },
                ),
              ],
            ],
          ),
          if (!compact) ...[const SizedBox(height: 16), searchField()],
          GenreFilterChoices(
            scope: 'db:${draft.zone}',
            directory: draft.isActor
                ? widget.actorOptions?.genres ?? const []
                : null,
            tags: {
              ...draft.tags,
              if (mergeSingle && draft.flags.contains('s'))
                '28': singleGenre.name,
            },
            keyword: keyword,
            enabled: !saving,
            onChanged: (tags) => setState(() {
              draft = draft.copyWith(
                tags: {
                  for (final e in tags.entries)
                    if (!mergeSingle || e.key != '28') e.key: e.value,
                },
                flags: mergeSingle
                    ? [
                        ...draft.flags.where((f) => f != 's'),
                        if (tags.containsKey('28')) 's',
                      ]
                    : draft.flags,
              );
            }),
          ),
          if (!valid)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('账号状态已变化，请关闭后重试'),
            ),
        ],
      ),
    );
  }
}
