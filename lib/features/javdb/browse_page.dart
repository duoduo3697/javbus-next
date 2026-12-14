import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/filter_summary.dart';
import 'browse_filter.dart';
import 'supplement_catalog.dart';
import 'supplement_state.dart';

final browseFilterProvider =
    NotifierProvider.family<BrowseFilters, BrowseFilter, int>(
      BrowseFilters.new,
    );

class BrowseFilters extends Notifier<BrowseFilter> {
  BrowseFilters(this.zone);
  final int zone;
  @override
  BrowseFilter build() {
    if (!const [3, 4].contains(zone)) throw ArgumentError.value(zone);
    final prefs = ref.read(preferencesProvider);
    try {
      final value = BrowseFilter.parse(prefs.getString('browse.$zone') ?? '');
      if (value.zone == zone) return value;
    } on Object {
      /* Old range preferences remain a valid initial condition. */
    }
    return BrowseFilter(
      zone: zone,
      flags: zone == 3 && prefs.getString('library.fc2.movieRange') == 'magnet'
          ? ['m']
          : [],
    );
  }

  Future<void> select(BrowseFilter value) async {
    final validated = BrowseFilter.parse(value.key);
    if (validated.zone != zone) throw const CatalogFailure('筛选分区不匹配');
    if (!await ref
        .read(preferencesProvider)
        .setString('browse.$zone', value.key)) {
      throw const CatalogFailure('筛选未保存，请重试');
    }
    if (ref.mounted) state = validated;
  }
}

final browseTagsProvider = FutureProvider.autoDispose
    .family<List<BrowseTagGroup>, int>((ref, zone) async {
      ref.watch(supplementStatusProvider);
      if (!ref.watch(supplementAvailableProvider)) {
        throw const CatalogAccessFailure('当前内容暂不可用');
      }
      final repo = ref.watch(catalogProvider);
      if (repo is! SupplementCatalog) throw const CatalogFailure('筛选目录暂不可用');
      return repo.fetchBrowseTags(zone);
    }, retry: (_, _) => null);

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

class _BrowseSheet extends ConsumerStatefulWidget {
  const _BrowseSheet({required this.zone});
  final int zone;
  @override
  ConsumerState<_BrowseSheet> createState() => _BrowseSheetState();
}

class _BrowseSheetState extends ConsumerState<_BrowseSheet> {
  late BrowseFilter draft;
  late String? owner;
  late int? revision;
  bool saving = false;
  String keyword = '';
  @override
  void initState() {
    super.initState();
    draft = ref.read(browseFilterProvider(widget.zone));
    final session = ref.read(supplementSessionProvider);
    owner = session?.owner;
    revision = session?.revision;
  }

  bool get valid {
    final s = ref.read(supplementSessionProvider);
    return s?.available == true && s?.owner == owner && s?.revision == revision;
  }

  Widget heading(String label) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
  );
  void toggleFlag(String flag) => setState(() {
    final values = [...draft.flags];
    values.contains(flag) ? values.remove(flag) : values.add(flag);
    draft = draft.copyWith(flags: values);
  });
  void toggleTag(String id, String name) => setState(() {
    final values = {...draft.tags};
    values.containsKey(id) ? values.remove(id) : values[id] = name;
    draft = draft.copyWith(tags: values);
  });
  @override
  Widget build(BuildContext context) {
    ref.watch(supplementStatusProvider);
    final metadata = ref.watch(browseTagsProvider(widget.zone));
    final groups = metadata.asData?.value ?? <BrowseTagGroup>[];
    Map<String, String> items(String id) =>
        groups.where((g) => g.id == id).firstOrNull?.items ?? {};
    final basic = items('main');
    final years = items('year'), months = items('month');
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final compact = MediaQuery.sizeOf(context).height - keyboard < 240;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + keyboard),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height - keyboard) * .85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!compact)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '筛选${draft.title}',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭筛选',
                      onPressed: saving ? null : () => Navigator.pop(context),
                      icon: const Icon(FLucideIcons.x),
                    ),
                  ],
                ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      heading('基本条件'),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in BrowseFilter.flagLabels.entries)
                            if (basic.containsKey(entry.key) ||
                                draft.flags.contains(entry.key))
                              ContentTag(
                                label: entry.value,
                                selected: draft.flags.contains(entry.key),
                                onPressed: saving
                                    ? null
                                    : () => toggleFlag(entry.key),
                              ),
                        ],
                      ),
                      heading('排序'),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in BrowseFilter.sortLabels.entries)
                            ContentTag(
                              label: entry.value,
                              selected: draft.sort == entry.key,
                              onPressed: saving
                                  ? null
                                  : () => setState(
                                      () => draft = draft.copyWith(
                                        sort: entry.key,
                                      ),
                                    ),
                            ),
                        ],
                      ),
                      heading('发行时间'),
                      Wrap(
                        spacing: 16,
                        runSpacing: 8,
                        children: [
                          AppMenuSelect<String>(
                            label: '年份',
                            value: draft.year?.toString() ?? '',
                            options: [
                              ('', '全部年份'),
                              for (final entry in years.entries)
                                (entry.key, '${entry.value} 年'),
                              if (draft.year != null &&
                                  !years.containsKey('${draft.year}'))
                                ('${draft.year}', '${draft.year} 年'),
                            ],
                            onChanged: saving
                                ? (_) {}
                                : (v) => setState(
                                    () => draft = draft.copyWith(
                                      year: int.tryParse(v),
                                      clearYear: v.isEmpty,
                                    ),
                                  ),
                          ),
                          AppMenuSelect<String>(
                            label: '月份',
                            value: draft.month?.toString() ?? '',
                            options: [
                              ('', '全部月份'),
                              for (final entry in months.entries)
                                (entry.key, '${entry.value} 月'),
                              if (draft.month != null &&
                                  !months.containsKey('${draft.month}'))
                                ('${draft.month}', '${draft.month} 月'),
                            ],
                            onChanged: saving
                                ? (_) {}
                                : (v) => setState(
                                    () => draft = draft.copyWith(
                                      month: int.tryParse(v),
                                      clearMonth: v.isEmpty,
                                    ),
                                  ),
                          ),
                        ],
                      ),
                      heading('标签'),
                      TextField(
                        enabled: !saving,
                        decoration: const InputDecoration(
                          hintText: '搜索标签',
                          prefixIcon: Icon(FLucideIcons.search),
                        ),
                        onChanged: (v) =>
                            setState(() => keyword = v.trim().toLowerCase()),
                      ),
                      for (final group in groups.where(
                        (g) => !const ['main', 'year', 'month'].contains(g.id),
                      ))
                        if (keyword.isEmpty ||
                            group.items.values.any(
                              (name) => name.toLowerCase().contains(keyword),
                            ))
                          ExpansionTile(
                            key: ValueKey((group.id, keyword.isNotEmpty)),
                            initiallyExpanded: keyword.isNotEmpty,
                            tilePadding: EdgeInsets.zero,
                            title: Text(
                              '${group.name}${group.items.keys.any(draft.tags.containsKey) ? ' · ${group.items.keys.where(draft.tags.containsKey).length}' : ''}',
                            ),
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final entry in group.items.entries)
                                        if (keyword.isEmpty ||
                                            entry.value.toLowerCase().contains(
                                              keyword,
                                            ))
                                          ContentTag(
                                            label: entry.value,
                                            selected: draft.tags.containsKey(
                                              entry.key,
                                            ),
                                            onPressed: saving
                                                ? null
                                                : () => toggleTag(
                                                    entry.key,
                                                    entry.value,
                                                  ),
                                          ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                      if (draft.tags.isNotEmpty) ...[
                        heading('已选标签'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final entry in draft.tags.entries)
                              ContentTag(
                                label: entry.value,
                                selected: true,
                                onPressed: saving
                                    ? null
                                    : () => toggleTag(entry.key, entry.value),
                              ),
                          ],
                        ),
                      ],
                      if (metadata.isLoading)
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      if (metadata.hasError)
                        StatusView(
                          message: '筛选目录加载失败，已有条件保留',
                          action: '重试',
                          onAction: () =>
                              ref.invalidate(browseTagsProvider(widget.zone)),
                        ),
                      if (!valid)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text('账号状态已变化，请关闭后重试'),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: compact ? 0 : 20),
              Row(
                children: [
                  FButton(
                    variant: .outline,
                    onPress: saving
                        ? null
                        : () => setState(
                            () => draft = BrowseFilter(zone: widget.zone),
                          ),
                    child: const Text('重置'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FButton(
                      onPress: saving || !valid
                          ? null
                          : () async {
                              setState(() => saving = true);
                              try {
                                await ref
                                    .read(
                                      browseFilterProvider(widget.zone)
                                          .notifier,
                                    )
                                    .select(draft);
                                if (context.mounted && valid) {
                                  Navigator.pop(context);
                                }
                              } catch (_) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('筛选未保存，请重试')),
                                  );
                                }
                              } finally {
                                if (mounted) setState(() => saving = false);
                              }
                            },
                      child: Text(saving ? '应用中…' : '应用筛选'),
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
