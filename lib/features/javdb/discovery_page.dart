import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/filter_summary.dart';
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
    if (!await ref
        .read(preferencesProvider)
        .setString('discovery.filter', value.key)) {
      throw const CatalogFailure('筛选未保存，请重试');
    }
    if (ref.mounted) state = value;
  }
}

class DiscoveryFilterButton extends ConsumerWidget {
  const DiscoveryFilterButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(discoveryFilterProvider).conditions.length;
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
            .select(const DiscoveryFilter());
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('筛选未保存，请重试')));
        }
      }
    }

    return ContentFeed(
      key: ValueKey((session.owner, session.revision, filter.key)),
      query: FeedQuery(ContentKind.movie, filter: filter.key),
      fixedMovieRange: MovieRange.all,
      showRank: true,
      movieControls: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FilterSummary(
            conditions: [
              for (final label in filter.conditions)
                (label: label, onPressed: () => showDiscoveryFilters(context)),
            ],
            onReset: reset,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              filter.kind == DiscoveryKind.top250
                  ? '${filter.label} · ${filter.zoneLabel}'
                  : '${filter.label} · ${filter.periodLabel}',
              style: TextStyle(color: context.theme.colors.mutedForeground),
            ),
          ),
        ],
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
        draft = DiscoveryFilter(
          kind: kind,
          zone: kind == DiscoveryKind.playback ? null : JavdbZone.censored,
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
              onPressed: saving ? null : () => onChanged(key),
            ),
        ],
      ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    ref.watch(supplementStatusProvider);
    final available = valid;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '筛选发现',
                      style: TextStyle(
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
                      choices(
                        '榜单类型',
                        [
                          (DiscoveryKind.movies, '影片排行'),
                          (DiscoveryKind.top250, 'Top 250'),
                          (DiscoveryKind.playback, '播放排行'),
                        ],
                        draft.kind,
                        (v) => update(kind: v),
                      ),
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
                              : update(
                                  zone: v == 3
                                      ? JavdbZone.fc2
                                      : JavdbZone.censored,
                                ),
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
                          const Text(
                            '年份榜展示该年度的全站排行。',
                            style: TextStyle(fontSize: 12),
                          ),
                        ],
                      ] else
                        const Padding(
                          padding: EdgeInsets.only(top: 16),
                          child: Text(
                            '按站点返回的全站播放排行展示。',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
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
                      if (!available)
                        const Padding(
                          padding: EdgeInsets.only(top: 16),
                          child: Text('账号状态已变化，请关闭后重试'),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  FButton(
                    variant: .outline,
                    onPress: saving
                        ? null
                        : () => setState(() => draft = const DiscoveryFilter()),
                    child: const Text('重置'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FButton(
                      onPress: saving || !available
                          ? null
                          : () async {
                              setState(() => saving = true);
                              try {
                                await ref
                                    .read(discoveryFilterProvider.notifier)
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
                      child: Text(saving ? '正在保存…' : '应用筛选'),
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
