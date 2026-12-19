part of 'content_widgets.dart';

/// Correct during layout so inserting an exact match does not paint a jumped frame.
class _GridScrollCorrection extends SingleChildRenderObjectWidget {
  const _GridScrollCorrection({required this.correction, required super.child});
  final double correction;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGridScrollCorrection()..correction = correction;
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGridScrollCorrection renderObject,
  ) => renderObject.correction = correction;
}

class _RenderGridScrollCorrection extends RenderProxySliver {
  double _correction = 0;
  set correction(double value) {
    if (_correction == value) return;
    _correction = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    if (_correction.abs() > .01) {
      final value = _correction;
      _correction = 0;
      geometry = SliverGeometry(scrollOffsetCorrection: value);
      return;
    }
    super.performLayout();
  }
}

class ItemCard extends ConsumerWidget {
  const ItemCard({
    super.key,
    required this.item,
    this.onTap,
    this.showReleaseDate = true,
    this.sourceId,
    this.rank,
    this.annotation,
  });
  final CatalogItem item;
  final String? sourceId, annotation;
  final int? rank;
  final VoidCallback? onTap;
  final bool showReleaseDate;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actor = item.kind == ContentKind.actress;
    final source = ref.watch(supplementAvailableProvider)
        ? catalogSource(item.id)
        : null;
    if (!actor) {
      return MovieCard(
        id: item.id,
        content: MovieCardContent.fromItem(
          item,
          showReleaseDate: showReleaseDate,
          rank: rank,
          history: annotation,
          source: ref.watch(supplementAvailableProvider)
              ? catalogSource(sourceId ?? item.id)
              : null,
        ),
        onTap: onTap ?? () => openItem(context, item),
        poster: item.coverUrl != null && item.pageUrl != null
            ? CatalogImage(
                url: item.coverUrl!,
                referer: item.pageUrl!,
                aspectRatio: null,
                fit: BoxFit.cover,
                borderRadius: BorderRadius.zero,
                backgroundColor: context.theme.colors.background,
                maxDecodeWidth: 960,
              )
            : Center(
                child: Icon(
                  FLucideIcons.imageOff,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
      );
    }
    Widget image() => item.coverUrl != null && item.pageUrl != null
        ? CatalogImage(
            url: item.coverUrl!,
            referer: item.pageUrl!,
            aspectRatio: actor ? 1 : .8,
            maxDecodeWidth: actor ? 320 : 960,
          )
        : AspectRatio(
            aspectRatio: actor ? 1 : .8,
            child: ColoredBox(
              color: context.theme.colors.muted,
              child: Center(
                child: Icon(
                  actor ? FLucideIcons.userRound : FLucideIcons.imageOff,
                ),
              ),
            ),
          );
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap ?? () => openItem(context, item),
        child: Column(
          crossAxisAlignment: actor
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            if (actor)
              Center(
                child: SizedBox.square(
                  dimension: 80,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: IgnorePointer(child: image()),
                  ),
                ),
              )
            else
              image(),
            const SizedBox(height: 10),
            Text(
              item.displayTitle,
              maxLines: actor ? 2 : 1,
              textAlign: actor ? TextAlign.center : TextAlign.start,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: actor ? 1.3 : null,
              ),
            ),
            if (actor && rank != null) ...[
              const SizedBox(height: 4),
              Text(
                '第 $rank 名',
                style: TextStyle(
                  fontSize: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
            ],
            if (actor && annotation?.isNotEmpty == true) ...[
              const SizedBox(height: 4),
              Text(
                annotation!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
            ],
            if (actor && source != null) ...[
              const SizedBox(height: 4),
              ContentTag.resource(label: source, compact: true),
            ],
            if (!actor) ...[
              const SizedBox(height: 4),
              Text(
                showReleaseDate
                    ? item.subtitle
                    : item.movieCode ?? item.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
              if (item.resourceTags.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final tag in item.resourceTags)
                      ContentTag.resource(label: tag, compact: true),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class ItemGrid extends ConsumerStatefulWidget {
  const ItemGrid({
    super.key,
    required this.items,
    this.showReleaseDate = true,
    this.showRank = false,
    this.onOpen,
    this.badges = const {},
    this.sourceIds = const {},
    this.preserveVisibleItem = false,
  });
  final List<CatalogItem> items;
  final bool preserveVisibleItem;
  final bool showReleaseDate;
  final bool showRank;
  final ValueChanged<CatalogItem>? onOpen;
  final Map<String, String> badges;
  final Map<String, String> sourceIds;
  @override
  ConsumerState<ItemGrid> createState() => _ItemGridState();
}

class _ItemGridState extends ConsumerState<ItemGrid> {
  List<CatalogItem>? _sourceItems;
  int _sourceLength = -1;
  List<CatalogItem> _visibleItems = const [];
  List<CatalogItem> get items {
    if (!identical(_sourceItems, widget.items) ||
        _sourceLength != widget.items.length) {
      _sourceItems = widget.items;
      _sourceLength = widget.items.length;
      _visibleItems = widget.items
          .where((item) => !isRemovedOnlineContent(item))
          .toList();
    }
    return _visibleItems;
  }

  bool get showReleaseDate => widget.showReleaseDate;
  bool get showRank => widget.showRank;
  ValueChanged<CatalogItem>? get onOpen => widget.onOpen;
  Map<String, String> get badges => widget.badges;
  Object? metricsKey;
  MovieGridMetrics? metrics;
  Object? actorMetricsKey;
  ActorGridMetrics? actorMetrics;
  List<String> anchorIds = const [];
  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final showSource =
          ref.watch(supplementAvailableProvider) &&
          items.any((item) => catalogSource(item.id) != null);
      final actors =
          items.isNotEmpty &&
          items.every((item) => item.kind == ContentKind.actress);
      Widget grid(SliverGridDelegate delegate) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        sliver: SliverGrid(
          delegate: SliverChildBuilderDelegate(
            (context, index) => ItemCard(
              key: ValueKey(items[index].id),
              item: items[index],
              sourceId: widget.sourceIds[items[index].id],
              showReleaseDate: showReleaseDate,
              rank: showRank ? index + 1 : null,
              annotation: badges[items[index].id],
              onTap: onOpen == null ? null : () => onOpen!(items[index]),
            ),
            childCount: items.length,
          ),
          gridDelegate: delegate,
        ),
      );
      if (actors) {
        final key = (
          items,
          items.length,
          constraints.crossAxisExtent,
          MediaQuery.of(context),
          Theme.of(context),
          showSource,
          showRank,
          badges,
        );
        if (actorMetricsKey != key) {
          actorMetricsKey = key;
          actorMetrics = ActorGridMetrics(
            context,
            constraints.crossAxisExtent,
            items,
            showSource: showSource,
            showRank: showRank,
            annotations: badges,
          );
        }
        return grid(actorMetrics!.delegate);
      }
      return Consumer(
        builder: (context, ref, _) {
          final size = movieTablet(context)
              ? ref.watch(movieCardSizeProvider)
              : MovieCardSize.medium;
          // One geometry result per data/layout revision, not per scroll offset.
          final key = (
            items,
            items.length,
            constraints.crossAxisExtent,
            MediaQuery.of(context),
            Theme.of(context),
            size,
            showSource,
            showReleaseDate,
            widget.sourceIds,
            showRank,
            badges,
          );
          var correction = 0.0;
          if (metricsKey != key) {
            final previous = metrics;
            metricsKey = key;
            metrics = MovieGridMetrics(
              context,
              constraints.crossAxisExtent,
              size,
              contents: [
                for (var index = 0; index < items.length; index++)
                  MovieCardContent.fromItem(
                    items[index],
                    rank: showRank ? index + 1 : null,
                    history: badges[items[index].id],
                    showReleaseDate: showReleaseDate,
                    source: showSource
                        ? catalogSource(
                            widget.sourceIds[items[index].id] ??
                                items[index].id,
                          )
                        : null,
                  ),
              ],
            );
            if (widget.preserveVisibleItem &&
                previous != null &&
                anchorIds.isNotEmpty &&
                constraints.scrollOffset > 8) {
              final row = previous.rowAt(constraints.scrollOffset - 8);
              final oldIndex = row * previous.columns;
              if (oldIndex >= 0 && oldIndex < anchorIds.length) {
                final newIndex = items.indexWhere(
                  (item) => item.id == anchorIds[oldIndex],
                );
                if (newIndex >= 0) {
                  correction =
                      metrics!.offsetForIndex(newIndex) -
                      previous.rowOffsets[row];
                }
              }
            }
            anchorIds = widget.preserveVisibleItem
                ? items.map((item) => item.id).toList()
                : const [];
          }
          return _GridScrollCorrection(
            correction: correction,
            child: grid(metrics!.delegate),
          );
        },
      );
    },
  );
}
