import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import 'movie_works_app_bar.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/content_widgets.dart';
import '../javdb/supplement_state.dart';
import '../javdb/browse_filter.dart';
import '../javdb/browse_page.dart';
import '../../shared/widgets/filter_summary.dart';
import '../../shared/widgets/filter_panel.dart';

import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/favorite_icon.dart';

import 'package:go_router/go_router.dart';

class ActressDetail extends ConsumerStatefulWidget {
  const ActressDetail({
    super.key,
    required this.item,
    this.onRefresh,
    this.refreshActor,
  });
  final CatalogItem item;
  final Future<void> Function()? onRefresh;
  final Future<CatalogItem?> Function()? refreshActor;
  @override
  ConsumerState<ActressDetail> createState() => _ActressDetailState();
}

class _ActressDetailState extends ConsumerState<ActressDetail> {
  // Reparent the same feed when rotating, retaining loaded works and pagination.
  var worksKey = GlobalKey();
  late FavoriteButtonController favoriteController;
  BrowseFilter? dbFilter;
  Object? ticket;
  String? feedIdentity;
  bool expanded = false;
  bool get dbActor =>
      widget.item.id.startsWith('javdb:actress:') &&
      widget.item.id.endsWith(':0');
  bool get fc2Works =>
      widget.item.id.startsWith('javdb:actress:') &&
      (widget.item.id.split(':').length == 3 || widget.item.id.endsWith(':3'));
  NotifierProvider<MovieRangeController, MovieRange> get rangeProvider =>
      fc2Works
      ? fc2MovieRangeProvider
      : dbActor
      ? dbMovieRangeProvider
      : movieRangeProvider;
  MovieRange get defaultRange =>
      fc2Works || dbActor ? MovieRange.all : MovieRange.busDefault;
  Object sessionTicket() {
    final session = ref.read(supplementSessionProvider);
    return (session?.owner, session?.revision, session?.available);
  }

  @override
  void initState() {
    super.initState();
    initialize();
  }

  void initialize() {
    expanded = false;
    dbFilter = dbActor
        ? BrowseFilter(
            zone: 0,
            entity: BrowseEntity(
              'actor',
              widget.item.id.split(':')[2],
              widget.item.title,
            ),
          )
        : null;
    ticket = sessionTicket();
    feedIdentity = null;
    worksKey = GlobalKey();
    favoriteController = FavoriteButtonController();
  }

  BrowseFilter currentFilter() => dbFilter!.copyWith(
    flags: [
      ...dbFilter!.flags.where((f) => f != 'm'),
      if (ref.read(dbMovieRangeProvider) == MovieRange.magnet) 'm',
    ],
  );
  Future<void> edit([String? group]) async {
    if (!dbActor) {
      await editRange();
      return;
    }
    final result = await editBrowseFilters(
      context,
      currentFilter(),
      initialGroup: group,
      actorOptions: widget.item.actressInfo?.workOptions,
      onApply: (value) async {
        if (!mounted || ticket != sessionTicket()) {
          throw const CatalogFailure('账号状态已变化');
        }
        await ref
            .read(dbMovieRangeProvider.notifier)
            .select(
              value.flags.contains('m') ? MovieRange.magnet : MovieRange.all,
              beforePublish: () async {
                if (!mounted || ticket != sessionTicket()) {
                  throw const CatalogFailure('账号状态已变化');
                }
                setState(() => dbFilter = value);
              },
            );
      },
    );
    if (mounted && result != null && ticket == sessionTicket()) {
      setState(() => dbFilter = result);
    }
  }

  Future<void> reset() async {
    try {
      if (!dbActor) {
        await ref.read(rangeProvider.notifier).select(defaultRange);
        return;
      }
      if (ticket != sessionTicket()) throw const CatalogFailure('账号状态已变化');
      await ref
          .read(dbMovieRangeProvider.notifier)
          .select(
            MovieRange.all,
            beforePublish: () async {
              if (!mounted || ticket != sessionTicket()) {
                throw const CatalogFailure('账号状态已变化');
              }
              setState(
                () =>
                    dbFilter = BrowseFilter(zone: 0, entity: dbFilter!.entity),
              );
            },
          );
    } catch (_) {
      if (mounted) {
        showAppFeedback(context, '筛选未保存，请重试');
      }
    }
  }

  Future<void> editRange() async {
    var draft = ref.read(rangeProvider);
    var busy = false;
    final provider = rangeProvider;
    await showFilterPanel<void>(
      context,
      simple: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (_, update) => FilterPanel(
          busy: busy,
          title: '资源',
          onReset: () => update(() => draft = defaultRange),
          onApply: () async {
            update(() => busy = true);
            try {
              await ref.read(provider.notifier).select(draft);
              if (sheetContext.mounted) Navigator.pop(sheetContext);
            } catch (_) {
              if (mounted) showAppFeedback(context, '筛选未保存，请重试');
              if (sheetContext.mounted) update(() => busy = false);
            }
          },
          groups: [
            FilterGroup(
              child: FilterChoices<MovieRange>(
                value: draft,
                options: const [
                  (MovieRange.all, '全部影片'),
                  (MovieRange.magnet, '已有磁力'),
                ],
                onChanged: busy ? null : (value) => update(() => draft = value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void didUpdateWidget(ActressDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      favoriteController.dispose();
      initialize();
    }
  }

  @override
  void dispose() {
    favoriteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    ref.watch(supplementStatusProvider);
    final range = ref.watch(rangeProvider);
    final filter = dbActor ? currentFilter() : null;
    final useEmbeddedWorks =
        filter == null ||
        (filter.tags.isEmpty &&
            filter.sort == BrowseSort.release &&
            filter.flags.every((flag) => flag == 'm'));
    final valid =
        !dbActor ||
        (ticket == sessionTicket() &&
            ref.read(supplementSessionProvider)?.available == true);
    if (filter != null && feedIdentity != filter.key) {
      feedIdentity = filter.key;
      worksKey = GlobalKey();
    }
    return Scaffold(
      appBar: movieWorksAppBar(
        context,
        onFilter: valid ? edit : null,
        title: Semantics(
          namesRoute: true,
          label: '演员资料',
          child: const SizedBox.shrink(),
        ),
      ),
      body: !valid
          ? StatusView(
              message: '账号状态已变化，请重新进入',
              action: '检查登录',
              onAction: () => context.push('/me/supplement'),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
                final wide = tablet
                    ? constraints.maxWidth >= math.max(840, 720 * scale) &&
                          constraints.maxWidth > constraints.maxHeight
                    : constraints.maxWidth >= 840 * math.max(1, scale);
                final works = ContentFeed(
                  key: worksKey,
                  onRefresh: widget.onRefresh,
                  refreshFirst:
                      widget.refreshActor != null &&
                          (filter == null || filter.conditions.isEmpty) &&
                          (!item.id.startsWith('javdb:') ||
                              range == MovieRange.all)
                      ? (range) async {
                          final actor = await widget.refreshActor!();
                          final info = actor?.actressInfo;
                          if (actor?.id != item.id ||
                              info == null ||
                              info.worksRange != range) {
                            return null;
                          }
                          if (info.worksError != null) throw info.worksError!;
                          return info.firstWorks;
                        }
                      : null,
                  query: FeedQuery(
                    ContentKind.movie,
                    filter: filter?.key ?? item.id,
                  ),
                  fixedMovieRange: range,
                  initialPage: useEmbeddedWorks
                      ? item.actressInfo?.firstWorks
                      : null,
                  initialError: useEmbeddedWorks
                      ? item.actressInfo?.worksError
                      : null,
                  initialMovieRange:
                      item.actressInfo?.worksRange ?? MovieRange.all,
                  emptyMessage: '暂时没有可见作品',
                  movieControls: filter != null
                      ? FilterSummary(
                          conditions: browseSummary(
                            filter,
                            edit,
                            actorOptions: item.actressInfo?.workOptions,
                          ),
                          onReset: reset,
                        )
                      : FilterSummary(
                          conditions: [
                            if (range != defaultRange)
                              (label: range.label, onPressed: edit),
                          ],
                          onReset: reset,
                        ),
                  headerSlivers: [
                    if (!wide)
                      SliverToBoxAdapter(
                        child: _ActorProfile(
                          expanded: expanded,
                          toggle: () => setState(() => expanded = !expanded),
                          favoriteController: favoriteController,
                          item: item,
                        ),
                      ),
                    if (!dbActor)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
                          child: Text(
                            '出演作品',
                            key: ValueKey('actor-works-heading'),
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1200),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: tablet
                                    ? (constraints.maxWidth * 0.302).clamp(
                                        292.0,
                                        316.0,
                                      )
                                    : 224,
                                child: RefreshIndicator(
                                  onRefresh: widget.onRefresh ?? () async {},
                                  child: SizedBox.expand(
                                    child: SingleChildScrollView(
                                      hitTestBehavior: HitTestBehavior.opaque,
                                      key: PageStorageKey(
                                        'actor-profile-${item.id}',
                                      ),
                                      physics:
                                          const AlwaysScrollableScrollPhysics(),
                                      child: _ActorProfile(
                                        favoriteController: favoriteController,
                                        item: item,
                                        sidebar: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              VerticalDivider(
                                width: 1,
                                color: context.theme.colors.border,
                              ),
                              Expanded(child: works),
                            ],
                          )
                        : works,
                  ),
                );
              },
            ),
    );
  }
}

class _ActorProfile extends StatelessWidget {
  const _ActorProfile({
    required this.item,
    required this.favoriteController,
    this.sidebar = false,
    this.expanded = false,
    this.toggle,
  });
  final CatalogItem item;
  final FavoriteButtonController favoriteController;
  final bool sidebar, expanded;
  final VoidCallback? toggle;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final portrait = SizedBox.square(
      key: const ValueKey('actor-portrait'),
      dimension: 80,
      child: item.coverUrl != null && item.pageUrl != null
          ? CatalogImage(
              url: item.coverUrl!,
              referer: item.pageUrl!,
              aspectRatio: 1,
              maxDecodeWidth: 256,
              maxDecodeHeight: 256,
              borderRadius: BorderRadius.circular(12),
            )
          : DecoratedBox(
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                FLucideIcons.userRound,
                color: colors.mutedForeground,
              ),
            ),
    );
    final name = Row(
      key: const ValueKey('actor-name-actions'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            item.displayTitle,
            key: const ValueKey('actor-name'),
            style: const TextStyle(
              fontSize: 24,
              height: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        SizedBox.square(
          dimension: 48,
          child: FavoriteButton(
            controller: favoriteController,
            id: item.id,
            item: item,
            iconSize: 20,
          ),
        ),
      ],
    );
    final fields = {...?item.actressInfo?.fields};
    List<MapEntry<String, String>> take(List<String> names) => [
      for (final key in names)
        if (fields.remove(key) case final String value) MapEntry(key, value),
    ];
    final identity = take(['年龄', '出生地']);
    final primary = take(['生日', '身高', '罩杯']);
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    if (!tablet && primary.length < 3) primary.addAll(take(['血型']));
    final measures = take(['胸围', '腰围', '臀围', if (tablet) '血型']);
    final extra = measures.length + fields.length;
    final needsControl = !tablet && !sidebar && extra > 2;
    final showAll = !needsControl || expanded;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final label = TextStyle(
      fontSize: 13,
      height: 1.5,
      color: colors.mutedForeground,
    );
    const value = TextStyle(fontSize: 14, height: 21 / 14);
    final rowLabel = label.copyWith(height: 21 / 13);
    Widget inline(MapEntry<String, String> entry) => Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(entry.key, style: rowLabel),
        const SizedBox(width: 8),
        Flexible(child: Text(entry.value, style: value)),
      ],
    );
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (needsControl)
          Row(
            children: [
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: name),
              ),
              Semantics(
                expanded: expanded,
                child: IconButton(
                  key: const ValueKey('actor-fields-toggle'),
                  tooltip: expanded ? '收起资料' : '展开资料',
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                    visualDensity: VisualDensity.standard,
                  ),
                  icon: Icon(
                    expanded
                        ? FLucideIcons.chevronUp
                        : FLucideIcons.chevronDown,
                    size: 18,
                    color: colors.mutedForeground,
                  ),
                  onPressed: toggle,
                ),
              ),
            ],
          )
        else
          name,
        if (identity.isNotEmpty)
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: identity.map(inline).toList(),
          ),
      ],
    );
    Widget fact(MapEntry<String, String> entry) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(entry.key, style: label),
        const SizedBox(height: 2),
        Text(entry.value, style: value.copyWith(fontWeight: FontWeight.w500)),
      ],
    );
    if (tablet) {
      final stats = [
        ...primary,
        ...measures,
        ...take(['作品总数']),
      ];
      final other = fields.entries.toList();
      final head = Row(
        children: [
          portrait,
          const SizedBox(width: 16),
          Expanded(child: title),
        ],
      );
      Widget field(MapEntry<String, String> e) => Row(
        key: ValueKey('detail-row-${e.key}'),
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(
            width: 88 * scale,
            child: Text(e.key, style: rowLabel),
          ),
          Expanded(child: Text(e.value, style: value)),
        ],
      );
      Widget supplemental(double gap) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, e) in other.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
              child: field(e),
            ),
        ],
      );
      if (sidebar) {
        return Padding(
          key: const ValueKey('actor-profile'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (scale > 1.1) ...[
                portrait,
                const SizedBox(height: 6),
                title,
              ] else
                head,
              if (stats.isNotEmpty) ...[
                const SizedBox(height: 18),
                for (final e in stats)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: field(e),
                  ),
              ],
              if (other.isNotEmpty) ...[
                const SizedBox(height: 10),
                Divider(height: 1, color: colors.border),
                const SizedBox(height: 15),
                supplemental(12),
              ],
            ],
          ),
        );
      }
      return Padding(
        key: const ValueKey('actor-profile'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: LayoutBuilder(
          builder: (context, box) {
            final units = box.maxWidth / scale;
            final columns = units >= 576 && item.displayTitle.length < 8;
            final singleLine = units >= stats.length * 61 + 56;
            final perRow = singleLine
                ? stats.length
                : units >= 415
                ? 4
                : 3;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (columns && other.isNotEmpty)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: head),
                      const SizedBox(width: 24),
                      Expanded(child: supplemental(9)),
                    ],
                  )
                else ...[
                  head,
                  if (other.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    supplemental(10),
                  ],
                ],
                if (stats.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  for (int start = 0; start < stats.length; start += perRow)
                    Padding(
                      padding: EdgeInsets.only(top: start == 0 ? 0 : 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (int i = 0; i < perRow; i++)
                            Expanded(
                              flex: i == 0 && primary.firstOrNull?.key == '生日'
                                  ? (singleLine ? 16 : 13)
                                  : 10,
                              child: start + i < stats.length
                                  ? fact(stats[start + i])
                                  : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 18),
                Divider(height: 1, color: colors.border),
                if (item.id.startsWith('javdb:') && item.id.endsWith(':0'))
                  const SizedBox(height: 8),
              ],
            );
          },
        ),
      );
    }
    final other = [
      ...take(['血型']),
      ...fields.entries,
    ];
    return Padding(
      key: const ValueKey('actor-profile'),
      padding: EdgeInsets.fromLTRB(16, 12, 16, sidebar ? 24 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sidebar) ...[
            portrait,
            const SizedBox(height: 8),
            title,
          ] else
            Row(
              children: [
                portrait,
                const SizedBox(width: 16),
                Expanded(child: title),
              ],
            ),
          LayoutBuilder(
            builder: (context, box) {
              // Keep the same column boundaries when fields are missing or expanded.
              final stacked = sidebar || box.maxWidth < 204 * scale;
              final first = math.max(box.maxWidth / 3, 96 * scale);
              Widget detail(MapEntry<String, String> e) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    SizedBox(
                      width: stacked
                          ? math.min(88 * scale, box.maxWidth * .46)
                          : first,
                      child: Text(e.key, style: rowLabel),
                    ),
                    Expanded(child: Text(e.value, style: value)),
                  ],
                ),
              );
              Widget group(List<MapEntry<String, String>> entries) {
                if (stacked) {
                  return Column(children: entries.map(detail).toList());
                }
                Widget cell(int i) => i < entries.length
                    ? fact(entries[i])
                    : const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: first, child: cell(0)),
                      Expanded(child: cell(1)),
                      Expanded(child: cell(2)),
                    ],
                  ),
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (primary.isNotEmpty) group(primary),
                  if (showAll) ...[
                    if (measures.isNotEmpty) group(measures),
                    for (final entry in other) detail(entry),
                  ],
                ],
              );
            },
          ),
          if (!sidebar) ...[
            const SizedBox(height: 16),
            Divider(color: colors.border, height: 1),
            if (item.id.startsWith('javdb:') && item.id.endsWith(':0'))
              const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}
