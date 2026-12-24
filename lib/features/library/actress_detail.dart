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
  bool get dbActor =>
      widget.item.id.startsWith('javdb:actress:') &&
      widget.item.id.endsWith(':0');
  bool get fc2Works =>
      widget.item.id.startsWith('javdb:actress:') &&
      (widget.item.id.split(':').length == 3 || widget.item.id.endsWith(':3'));
  NotifierProvider<MovieRangeController, MovieRange> get rangeProvider =>
      fc2Works ? fc2MovieRangeProvider : movieRangeProvider;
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
      if (ref.read(movieRangeProvider) == MovieRange.magnet) 'm',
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
            .read(movieRangeProvider.notifier)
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
        await ref.read(rangeProvider.notifier).select(MovieRange.all);
        return;
      }
      if (ticket != sessionTicket()) throw const CatalogFailure('账号状态已变化');
      await ref
          .read(movieRangeProvider.notifier)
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
          onReset: () => update(() => draft = MovieRange.all),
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
    ref.watch(movieRangeProvider);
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
                final wide = constraints.maxWidth >= 840 * math.max(1, scale);
                final works = ContentFeed(
                  key: worksKey,
                  onRefresh: widget.onRefresh,
                  refreshFirst:
                      widget.refreshActor != null &&
                          (filter == null || filter.conditions.isEmpty) &&
                          (!item.id.startsWith('javdb:') ||
                              ref.read(rangeProvider) == MovieRange.all)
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
                  fixedMovieRange: item.id.startsWith('javdb:')
                      ? ref.watch(rangeProvider)
                      : null,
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
                            if (ref.watch(rangeProvider) == MovieRange.magnet)
                              (label: '已有磁力', onPressed: edit),
                          ],
                          onReset: reset,
                        ),
                  headerSlivers: [
                    if (!wide)
                      SliverToBoxAdapter(
                        child: _ActorProfile(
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
                                width: 224,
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
  });
  final CatalogItem item;
  final FavoriteButtonController favoriteController;
  final bool sidebar;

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
    final fields =
        item.actressInfo?.fields.entries.toList() ??
        <MapEntry<String, String>>[];
    return Padding(
      key: const ValueKey('actor-profile'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sidebar) ...[
            portrait,
            const SizedBox(height: 12),
            name,
          ] else
            Row(
              children: [
                portrait,
                const SizedBox(width: 16),
                Expanded(child: name),
              ],
            ),
          if (fields.isNotEmpty) ...[
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final columns = constraints.maxWidth >= 520 * math.max(1, scale)
                    ? 2
                    : 1;
                return Wrap(
                  spacing: 24,
                  children: [
                    for (final field in fields)
                      SizedBox(
                        width:
                            (constraints.maxWidth - (columns - 1) * 24) /
                            columns,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: colors.border),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 56 * scale,
                                child: Text(
                                  field.key,
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.5,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  field.value,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
