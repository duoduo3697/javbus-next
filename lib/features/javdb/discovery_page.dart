import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/filter_summary.dart';
import '../../shared/widgets/filter_panel.dart';
import 'supplement_catalog.dart';
import 'weekly_recommendations.dart';
import 'weekly_recommendations_feed.dart';
import 'discovery_filter.dart';
import 'javdb_models.dart';
import 'supplement_state.dart';

final discoveryFilterProvider =
    NotifierProvider<DiscoveryFilters, DiscoveryFilter>(DiscoveryFilters.new);

class DiscoveryFilters extends Notifier<DiscoveryFilter> {
  @override
  DiscoveryFilter build() {
    try {
      return DiscoveryFilter.parse(
        ref.read(preferencesProvider).getString('discovery.filter') ?? '',
      );
    } on Object {
      return const DiscoveryFilter();
    }
  }

  Future<void> select(DiscoveryFilter value) async {
    DiscoveryFilter.parse(value.key);
    final session = ref.read(supplementSessionProvider);
    final ticket = session?.revision;
    if (session?.available != true) throw const CatalogAccessFailure('账号状态已变化');
    if (!await ref
        .read(preferencesProvider)
        .setString('discovery.filter', value.key)) {
      throw const CatalogFailure('筛选未保存，请重试');
    }
    if (ref.mounted && session!.available && session.revision == ticket) {
      state = value;
    }
  }
}

class DiscoveryFilterButton extends ConsumerWidget {
  const DiscoveryFilterButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(discoveryFilterProvider);
    final count = filter.conditions.length;
    if (filter.kind == DiscoveryKind.recommendations) {
      return IconButton(
        tooltip: '筛选发现',
        onPressed: () => showDiscoveryFilters(context),
        icon: const Icon(FLucideIcons.slidersHorizontal),
      );
    }
    return IconButton(
      tooltip: '筛选发现',
      onPressed: () => showDiscoveryFilters(context),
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

class DiscoveryFeed extends ConsumerWidget {
  const DiscoveryFeed({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(supplementAvailableProvider)) return const SizedBox.shrink();
    final filter = ref.watch(discoveryFilterProvider);
    final session = ref.watch(supplementSessionProvider)!;
    ref.watch(supplementStatusProvider);
    Future<void> reset() async {
      try {
        await ref
            .read(discoveryFilterProvider.notifier)
            .select(
              filter.kind == DiscoveryKind.recommendations
                  ? const DiscoveryFilter.recommendations()
                  : const DiscoveryFilter(),
            );
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('筛选未保存，请重试')));
        }
      }
    }

    if (filter.kind == DiscoveryKind.recommendations) {
      return WeeklyRecommendationsFeed(
        key: ValueKey((session.owner, session.revision, filter.key)),
        period: filter.recommendationPeriod,
        onEdit: () => showDiscoveryFilters(context),
        onReset: reset,
      );
    }
    return ContentFeed(
      key: ValueKey((session.owner, session.revision, filter.key)),
      query: FeedQuery(ContentKind.movie, filter: filter.key),
      fixedMovieRange: MovieRange.all,
      showRank: true,
      movieControls: FilterSummary(
        conditions: [
          for (final label in [
            filter.label,
            if (filter.kind != DiscoveryKind.playback) filter.zoneLabel,
            if (filter.kind != DiscoveryKind.top250) filter.periodLabel,
          ])
            (label: label, onPressed: () => showDiscoveryFilters(context)),
        ],
        onReset: reset,
        showReset: filter.conditions.isNotEmpty,
      ),
      emptyMessage: '当前榜单暂无影片',
    );
  }
}

Future<void> showDiscoveryFilters(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.theme.colors.background,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => const _DiscoverySheet(),
    );

class _DiscoverySheet extends ConsumerStatefulWidget {
  const _DiscoverySheet();
  @override
  ConsumerState<_DiscoverySheet> createState() => _DiscoverySheetState();
}

class _DiscoverySheetState extends ConsumerState<_DiscoverySheet> {
  late DiscoveryFilter draft;
  late String? owner;
  late int revision;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    draft = ref.read(discoveryFilterProvider);
    final session = ref.read(supplementSessionProvider);
    owner = session?.owner;
    revision = session?.revision ?? -1;
    if (draft.kind == DiscoveryKind.recommendations) loadPeriods();
  }

  bool get valid {
    final session = ref.read(supplementSessionProvider);
    return session?.available == true &&
        session?.owner == owner &&
        session?.revision == revision;
  }

  void update({
    DiscoveryKind? kind,
    JavdbZone? zone,
    JavdbPeriod? period,
    int? year,
    bool all = false,
  }) {
    setState(() {
      if (kind != null) {
        draft = kind == DiscoveryKind.recommendations
            ? const DiscoveryFilter.recommendations()
            : DiscoveryFilter(
                kind: kind,
                zone: kind == DiscoveryKind.playback
                    ? null
                    : JavdbZone.censored,
              );
      } else {
        draft = DiscoveryFilter(
          kind: draft.kind,
          zone: all || year != null ? null : zone ?? draft.zone,
          period: period ?? draft.period,
          year: zone != null || all ? null : year ?? draft.year,
        );
      }
    });
    if (draft.kind == DiscoveryKind.recommendations && periods.isEmpty) {
      loadPeriods();
    }
  }

  Widget choices<T>(
    String title,
    List<(T, String)> options,
    T value,
    ValueChanged<T> onChanged,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (key, label) in options)
            ContentTag(
              label: label,
              selected: key == value,
              onPressed: saving || !valid ? null : () => onChanged(key),
            ),
        ],
      ),
    ],
  );
  final periods = <RecommendationPeriod>[];
  int? nextPage = 1;
  bool loadingPeriods = false;
  Object? periodsError;

  Future<void> loadPeriods() async {
    if (loadingPeriods || nextPage == null || !valid) return;
    final page = nextPage!;
    setState(() {
      loadingPeriods = true;
      periodsError = null;
    });
    try {
      final repository = ref.read(catalogProvider);
      if (repository is! SupplementCatalog) {
        throw const CatalogFailure('推荐期次暂不可用');
      }
      final result = await repository.fetchRecommendationPeriods(page: page);
      if (!mounted || !valid) return;
      final seen = periods.map((p) => p.id).toSet();
      final added = result.items.where((p) => !seen.contains(p.id)).toList();
      if (added.isEmpty && result.items.isNotEmpty && result.nextPage != null) {
        throw const CatalogFailure('推荐期次分页未推进，请重试');
      }
      setState(() {
        periods.addAll(added);
        nextPage = result.nextPage;
      });
    } catch (failure) {
      if (mounted && valid) setState(() => periodsError = failure);
    } finally {
      if (mounted) setState(() => loadingPeriods = false);
    }
  }

  Widget periodChoices() {
    final selected = draft.recommendationPeriod;
    final repo = ref.read(catalogProvider);
    final outside = selected != -1 && !periods.any((p) => p.id == selected);
    Widget option(int id, String title, {bool latest = false}) =>
        RadioListTile<int>(
          value: id,
          title: Text(title),
          subtitle: null,
          secondary: latest
              ? Text(
                  '最新一期',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.theme.colors.mutedForeground,
                  ),
                )
              : null,
          contentPadding: EdgeInsets.zero,
          activeColor: context.theme.colors.primary,
          enabled: valid && !saving,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 20, bottom: 8),
          child: Text('期次', style: TextStyle(fontWeight: FontWeight.w600)),
        ),
        RadioGroup<int>(
          groupValue: periods.isNotEmpty && selected == periods.first.id
              ? -1
              : selected,
          onChanged: saving || !valid
              ? (_) {}
              : (id) => setState(() {
                  draft = DiscoveryFilter.recommendations(period: id!);
                }),
          child: Column(
            children: [
              option(
                -1,
                periods.isEmpty ? '最新一期' : periods.first.label,
                latest: periods.isNotEmpty,
              ),
              if (outside)
                option(
                  selected,
                  repo is SupplementCatalog
                      ? repo.recommendationPeriod(selected)?.label ??
                            '第 $selected 期'
                      : '第 $selected 期',
                ),
              for (final period in periods.skip(1))
                option(period.id, period.label),
            ],
          ),
        ),
        if (loadingPeriods)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (periodsError != null)
          TextButton(
            onPressed: valid && !saving ? loadPeriods : null,
            child: const Text('期次加载失败，重试'),
          )
        else if (nextPage != null)
          TextButton(
            onPressed: valid && !saving ? loadPeriods : null,
            child: const Text('加载更早期次'),
          ),
      ],
    );
  }

  Future<void> apply() async {
    if (!valid || saving) return;
    setState(() => saving = true);
    try {
      await ref.read(discoveryFilterProvider.notifier).select(draft);
      if (mounted && valid) Navigator.pop(context);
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
    final available = valid;
    return FilterPanel(
      busy: saving,
      onReset: !available
          ? null
          : () => setState(() {
              draft = draft.kind == DiscoveryKind.recommendations
                  ? const DiscoveryFilter.recommendations()
                  : const DiscoveryFilter();
            }),
      onApply: available ? apply : null,
      body: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          choices(
            '栏目',
            [
              (DiscoveryKind.recommendations, '每周推荐'),
              (DiscoveryKind.movies, '影片排行'),
              (DiscoveryKind.top250, 'Top 250'),
              (DiscoveryKind.playback, '播放排行'),
            ],
            draft.kind,
            (v) => update(kind: v),
          ),
          if (draft.kind == DiscoveryKind.recommendations)
            periodChoices()
          else ...[
            if (draft.kind != DiscoveryKind.playback) ...[
              choices(
                '影片范围',
                [
                  (0, '有码'),
                  (3, 'FC2'),
                  if (draft.kind == DiscoveryKind.top250) ...[
                    (-1, '全部影片'),
                    (-2, '按年份'),
                  ],
                ],
                draft.year != null ? -2 : draft.zone?.index ?? -1,
                (v) => v == -2
                    ? update(year: DateTime.now().year)
                    : v == -1
                    ? update(all: true)
                    : update(zone: v == 3 ? JavdbZone.fc2 : JavdbZone.censored),
              ),
              if (draft.year != null) ...[
                const SizedBox(height: 12),
                AppMenuSelect<int>(
                  label: '榜单年份',
                  value: draft.year!,
                  options: [
                    for (var y = DateTime.now().year; y >= 1970; y--)
                      (y, '$y 年'),
                  ],
                  onChanged: saving ? (_) {} : (v) => update(year: v),
                ),
              ],
            ],
            if (draft.kind != DiscoveryKind.top250)
              choices(
                '榜单周期',
                [
                  (JavdbPeriod.daily, '日榜'),
                  (JavdbPeriod.weekly, '周榜'),
                  (JavdbPeriod.monthly, '月榜'),
                ],
                draft.period,
                (v) => update(period: v),
              ),
          ],
          if (!available)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text('账号状态已变化，请关闭后重试'),
            ),
        ],
      ),
    );
  }
}
