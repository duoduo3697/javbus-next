import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';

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
        conditions: browseSummary(
          filter,
          (group) => showBrowseFilters(context, zone, group),
        ),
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

List<({String label, VoidCallback onPressed})> browseSummary(
  BrowseFilter filter,
  ValueChanged<String> open, {
  ActorWorkOptions? actorOptions,
}) {
  final labels = filter.isActor
      ? BrowseFilter.actorFlagLabels
      : BrowseFilter.flagLabels;
  final single = actorOptions?.flags.containsKey('s') == true
      ? actorOptions?.genres.where((g) => g.id == '28').firstOrNull
      : null;
  final resources = [
    for (final flag in labels.keys)
      if (filter.flags.contains(flag) && !(flag == 's' && single != null))
        actorOptions?.flags[flag] ?? labels[flag]!,
  ];
  final genres = [
    if (single != null && filter.flags.contains('s')) single.name,
    ...filter.tags.values,
  ];
  final date = [
    if (filter.year != null) '${filter.year} 年',
    if (filter.month != null) '${filter.month} 月',
  ];
  return [
    if (resources.isNotEmpty)
      (label: resources.join(' · '), onPressed: () => open('资源')),
    if (filter.sort != BrowseSort.release)
      (label: filter.sortLabel, onPressed: () => open('排序')),
    if (date.isNotEmpty) (label: date.join(' · '), onPressed: () => open('年月')),
    if (genres.isNotEmpty)
      (label: genres.join('、'), onPressed: () => open('分类')),
  ];
}

Future<void> showBrowseFilters(
  BuildContext context,
  int zone, [
  String? group,
]) => showFilterPanel<void>(
  context,
  builder: (_) => _BrowseSheet(zone: zone, initialGroup: group),
);

Future<BrowseFilter?> editBrowseFilters(
  BuildContext context,
  BrowseFilter initial, {
  required Future<void> Function(BrowseFilter) onApply,
  ActorWorkOptions? actorOptions,
  String? initialGroup,
}) => showFilterPanel<BrowseFilter>(
  context,
  builder: (_) => _BrowseSheet(
    initialGroup: initialGroup,
    zone: initial.zone,
    initial: initial,
    onApply: onApply,
    actorOptions: actorOptions,
  ),
);

class _BrowseSheet extends ConsumerStatefulWidget {
  const _BrowseSheet({
    required this.zone,
    this.initialGroup,
    this.initial,
    this.onApply,
    this.actorOptions,
  });
  final String? initialGroup;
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
  bool? yearOpen;
  String keyword = '';
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Widget dateOptions(Map<String, String> years, Map<String, String> months) {
    Widget toggle(bool year) {
      final value = year ? draft.year : draft.month;
      final unit = year ? '年' : '月';
      return TextButton(
        onPressed: saving
            ? null
            : () => setState(() => yearOpen = yearOpen == year ? null : year),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(value == null ? '全部$unit份' : '$value $unit')),
            const SizedBox(width: 8),
            Icon(
              yearOpen == year
                  ? FLucideIcons.chevronUp
                  : FLucideIcons.chevronDown,
              size: 16,
            ),
          ],
        ),
      );
    }

    final year = yearOpen == true;
    final value = year ? draft.year : draft.month;
    final choices = year ? years : months;
    final unit = year ? '年' : '月';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(spacing: 16, children: [toggle(true), toggle(false)]),
        if (yearOpen != null)
          FilterChoices<int?>(
            value: value,
            options: [
              (null, '全部$unit份'),
              for (final entry in choices.entries)
                if (int.tryParse(entry.key) != null)
                  (int.parse(entry.key), '${int.parse(entry.key)} $unit'),
              if (value != null && !choices.containsKey('$value'))
                (value, '$value $unit'),
            ],
            onChanged: saving
                ? null
                : (v) => setState(() {
                    draft = year
                        ? draft.copyWith(year: v, clearYear: v == null)
                        : draft.copyWith(month: v, clearMonth: v == null);
                    yearOpen = null;
                  }),
          ),
      ],
    );
  }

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
      initialGroup: widget.initialGroup,
      onReset: () => setState(() {
        draft = BrowseFilter(zone: widget.zone, entity: draft.entity);
        yearOpen = null;
        search.clear();
        keyword = '';
      }),
      onApply: valid ? apply : null,
      groups: [
        FilterGroup(
          title: '资源',
          child: Wrap(
            spacing: 8,
            children: [
              for (final entry
                  in (draft.isActor
                          ? widget.actorOptions?.flags ??
                                const <String, String>{}
                          : BrowseFilter.flagLabels)
                      .entries)
                if (draft.allowedFlags.contains(entry.key) &&
                    !(mergeSingle && entry.key == 's'))
                  ContentTag(
                    label: entry.value,
                    selected: draft.flags.contains(entry.key),
                    trailingIcon: draft.flags.contains(entry.key)
                        ? FLucideIcons.check
                        : null,
                    onPressed: saving
                        ? null
                        : () => setState(() {
                            final flags = [...draft.flags];
                            if (!flags.remove(entry.key)) flags.add(entry.key);
                            draft = draft.copyWith(flags: flags);
                          }),
                  ),
            ],
          ),
        ),
        if (draft.allowedSorts.length > 1)
          FilterGroup(
            title: '排序',
            child: FilterChoices<BrowseSort>(
              value: draft.sort,
              options: [
                for (final sort in draft.allowedSorts)
                  (sort, BrowseFilter.sortLabels[sort]!),
              ],
              onChanged: saving
                  ? null
                  : (v) => setState(() => draft = draft.copyWith(sort: v)),
            ),
          ),
        if (draft.entity == null)
          FilterGroup(
            title: '年月',
            fullWidth: true,
            child: dateOptions(years, months),
          ),
        FilterGroup(
          title: '分类',
          fullWidth: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilterSearch(
                controller: search,
                onChanged: (v) => setState(() => keyword = v),
              ),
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
        ),
      ],
    );
  }
}
