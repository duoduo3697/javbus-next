part of 'content_widgets.dart';

/// Apply a one-off offset during layout, before the grid paints its new rows.
class GridScrollCorrection extends SingleChildRenderObjectWidget {
  const GridScrollCorrection({
    super.key,
    required this.correction,
    required super.child,
  });
  final double correction;
  @override
  RenderGridScrollCorrection createRenderObject(BuildContext context) =>
      RenderGridScrollCorrection()..correction = correction;
  @override
  void updateRenderObject(
    BuildContext context,
    RenderGridScrollCorrection renderObject,
  ) => renderObject.correction = correction;
}

class RenderGridScrollCorrection extends RenderProxySliver {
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

/// Maps the old viewport centre into the new rows of a scrolling film list.
/// In a dated list only the group that owned the centre may correct the
/// position. The last group handles the bottom, including the list footer.
class MovieGridAnchor {
  const MovieGridAnchor({this.headerExtent = 0, this.last = true});

  final double headerExtent;
  final bool last;

  double correction(
    BuildContext context,
    SliverConstraints? before,
    SliverConstraints after,
    MovieGridMetrics? old,
    MovieGridMetrics next,
    EdgeInsets padding,
  ) {
    if (before == null ||
        old == null ||
        before.crossAxisExtent == after.crossAxisExtent ||
        before.remainingPaintExtent <= 0 ||
        old.rowHeights.isEmpty ||
        next.rowHeights.isEmpty) {
      return 0;
    }
    // Sliver scrollOffset stops at zero while a preceding header is visible.
    final height = before.viewportMainAxisExtent;
    final top = before.scrollOffset > 0
        ? before.scrollOffset
        : before.remainingPaintExtent - height;
    final pixels = before.precedingScrollExtent + top;
    if (pixels <= .5) return 0;
    final shift = after.precedingScrollExtent - before.precedingScrollExtent;
    final position = Scrollable.of(context).position;
    final resize = height - after.viewportMainAxisExtent;
    if (position.hasContentDimensions &&
        position.maxScrollExtent > 0 &&
        pixels >= position.maxScrollExtent - .5) {
      // The footer is outside the grid. Preserve it without estimating its height.
      return last
          ? shift + resize + next.rowOffsets.last - old.rowOffsets.last
          : 0;
    }

    final center = top + height / 2;
    final extent =
        old.rowOffsets.last - MovieCardLayout.rowGap + padding.vertical;
    if (center < -headerExtent || center >= extent) return 0;
    final y = center - padding.top;
    final mapped = next.remapOffset(old, y);
    return math.max(-pixels, shift + resize / 2 + mapped - y);
  }
}

typedef MovieGroup = ({String title, List<CatalogItem> members});

MovieCardContent _gridContent(
  CatalogItem item,
  MovieGroup? group, {
  required bool showReleaseDate,
  required bool hasAction,
  String? source,
  String? history,
  int? rank,
}) => group == null
    ? MovieCardContent.fromItem(
        item,
        showReleaseDate: showReleaseDate,
        rank: rank,
        history: history,
        source: source,
        hasAction: hasAction,
      )
    : MovieCardContent(
        title: group.title,
        history: '片单 · ${group.members.length} 部影片',
        hasAction: hasAction,
      );

class ItemCard extends ConsumerWidget {
  const ItemCard({
    super.key,
    required this.item,
    this.onTap,
    this.showReleaseDate = true,
    this.sourceId,
    this.rank,
    this.annotation,
    this.group,
    this.onManage,
    this.selected,
  });
  final CatalogItem item;
  final MovieGroup? group;
  final VoidCallback? onManage;
  final bool? selected;
  final String? sourceId, annotation;
  final int? rank;
  final VoidCallback? onTap;
  final bool showReleaseDate;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actor = item.kind == ContentKind.actress;
    final showSource = ref.watch(supplementAvailableProvider);
    final source = showSource
        ? catalogSource(actor ? item.id : sourceId ?? item.id)
        : null;
    if (!actor) {
      Widget poster(CatalogItem item) =>
          item.coverUrl != null && item.pageUrl != null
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
            );
      final collection = group;
      return MovieCard(
        id: item.id,
        content: _gridContent(
          item,
          collection,
          showReleaseDate: showReleaseDate,
          rank: rank,
          history: annotation,
          source: source,
          hasAction: onManage != null,
        ),
        selected: selected,
        onTap: onTap ?? () => openItem(context, item),
        onLongPress: onManage,
        metadataAction: onManage == null
            ? null
            : CardActionButton(
                label: collection == null ? '管理收藏影片' : '管理片单',
                onPressed: onManage,
              ),
        trimPosterBorder: collection == null,
        poster: collection == null
            ? poster(item)
            : FilmGroupCover(collection.members.take(4).map(poster).toList()),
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
    this.onManage,
    this.groups = const {},
    this.isSelected,
    this.badges = const {},
    this.sourceIds = const {},
    this.preserveVisibleItem = false,
    this.resizeAnchor,
  });
  final List<CatalogItem> items;
  final bool preserveVisibleItem;
  final MovieGridAnchor? resizeAnchor;
  final bool showReleaseDate;
  final bool showRank;
  final ValueChanged<CatalogItem>? onOpen, onManage;
  final Map<String, MovieGroup> groups;
  final bool Function(CatalogItem)? isSelected;
  final Map<String, String> badges;
  final Map<String, String> sourceIds;
  @override
  ConsumerState<ItemGrid> createState() => _ItemGridState();
}

class _ItemGridState extends ConsumerState<ItemGrid> {
  List<CatalogItem>? _sourceItems;
  int _sourceLength = -1;
  List<CatalogItem> _visibleItems = const [];
  bool actors = false, hasSource = false;
  List<CatalogItem> get items {
    if (!identical(_sourceItems, widget.items) ||
        _sourceLength != widget.items.length) {
      _sourceItems = widget.items;
      _sourceLength = widget.items.length;
      _visibleItems = widget.items
          .where((item) => !isRemovedOnlineContent(item))
          .toList();
      actors =
          _visibleItems.isNotEmpty &&
          _visibleItems.every((item) => item.kind == ContentKind.actress);
      hasSource = _visibleItems.any((item) => catalogSource(item.id) != null);
    }
    return _visibleItems;
  }

  bool get showReleaseDate => widget.showReleaseDate;
  bool get showRank => widget.showRank;
  ValueChanged<CatalogItem>? get onOpen => widget.onOpen;
  Map<String, String> get badges => widget.badges;
  Object? layout;
  SliverConstraints? _viewport;
  MovieGridMetrics? metrics;
  ActorGridMetrics? actorMetrics;
  List<CatalogItem> measured = const [];

  Map<String, String> measuredBadges = const {}, measuredSources = const {};

  int _unchanged(Object nextLayout, List<CatalogItem> next) {
    if (layout != nextLayout ||
        !mapEquals(measuredBadges, badges) ||
        !mapEquals(measuredSources, widget.sourceIds)) {
      return 0;
    }
    var i = 0;
    while (i < measured.length && i < next.length) {
      final old = measured[i], item = next[i];
      // A refresh may replace every model while keeping the visible fields.
      // Always bind cards to the new models, even when the row heights match.
      if (!identical(old, item) &&
          (old.id != item.id ||
              old.displayTitle != item.displayTitle ||
              (!actors &&
                  (old.movieCode != item.movieCode ||
                      (showReleaseDate &&
                          old.releaseDate != item.releaseDate) ||
                      !listEquals(old.resourceTags, item.resourceTags))))) {
        break;
      }
      i++;
    }
    return i;
  }

  @override
  Widget build(BuildContext context) {
    final items = this.items;
    final showSource = ref.watch(supplementAvailableProvider) && hasSource;
    final tablet = movieTablet(context);
    final size = !actors && tablet
        ? ref.watch(movieCardSizeProvider)
        : MovieCardSize.medium;
    final geometry = (
      tablet,
      size,
      actors,
      showReleaseDate,
      showSource,
      showRank,
      widget.groups,
      widget.onManage != null,
      MediaQuery.textScalerOf(context),
      Theme.of(context).textTheme.bodyMedium,
      Directionality.of(context),
    );
    // Scrolling changes SliverConstraints every frame. Only a width change
    // requires a new grid within this build. Data and style changes rebuild
    // the parent, giving the delegate fresh callbacks and a fresh child.
    double? lastWidth;
    Widget? child;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final before = _viewport;
        _viewport = constraints;
        final width = constraints.crossAxisExtent;
        if (lastWidth == width && child != null) return child!;
        lastWidth = width;
        final key = (width, geometry);
        const padding = EdgeInsets.fromLTRB(16, 8, 16, 16);
        Widget grid(SliverGridDelegate delegate) => SliverPadding(
          padding: padding,
          sliver: SliverGrid(
            delegate: SliverChildBuilderDelegate(
              (context, index) => ItemCard(
                key: ValueKey(items[index].id),
                item: items[index],
                sourceId: widget.sourceIds[items[index].id],
                showReleaseDate: showReleaseDate,
                rank: showRank ? index + 1 : null,
                group: widget.groups[items[index].id],
                onManage: widget.onManage == null
                    ? null
                    : () => widget.onManage!(items[index]),
                selected: widget.isSelected?.call(items[index]),
                annotation: badges[items[index].id],
                onTap: onOpen == null ? null : () => onOpen!(items[index]),
              ),
              childCount: items.length,
            ),
            gridDelegate: delegate,
          ),
        );
        var correction = 0.0;
        if (layout != key ||
            !identical(measured, items) ||
            !identical(measuredBadges, badges) ||
            !identical(measuredSources, widget.sourceIds)) {
          final same = _unchanged(key, items);
          final reuseAll =
              same == items.length && same == measured.length && layout == key;
          if (!reuseAll && actors) {
            actorMetrics = ActorGridMetrics(
              context,
              width,
              items,
              showSource: showSource,
              showRank: showRank,
              annotations: badges,
              previous: actorMetrics,
              unchanged: same,
            );
            metrics = null;
          } else if (!reuseAll) {
            final previous = metrics;
            metrics = MovieGridMetrics.indexed(
              context,
              constraints.crossAxisExtent,
              size,
              count: items.length,
              previous: previous,
              unchanged: same,
              contentAt: (index) => _gridContent(
                items[index],
                widget.groups[items[index].id],
                hasAction: widget.onManage != null,
                rank: showRank ? index + 1 : null,
                history: badges[items[index].id],
                showReleaseDate: showReleaseDate,
                source: showSource
                    ? catalogSource(
                        widget.sourceIds[items[index].id] ?? items[index].id,
                      )
                    : null,
              ),
            );
            if (widget.resizeAnchor != null &&
                previous != null &&
                before != null &&
                before.crossAxisExtent != width &&
                listEquals(measured, items)) {
              correction = widget.resizeAnchor!.correction(
                context,
                before,
                constraints,
                previous,
                metrics!,
                padding,
              );
            } else if (widget.preserveVisibleItem &&
                previous != null &&
                measured.isNotEmpty &&
                constraints.scrollOffset > 8) {
              final row = previous.rowAt(constraints.scrollOffset - 8);
              final oldIndex = row * previous.columns;
              if (oldIndex >= same && oldIndex < measured.length) {
                final newIndex = items.indexWhere(
                  (item) => item.id == measured[oldIndex].id,
                );
                if (newIndex >= 0) {
                  correction =
                      metrics!.offsetForIndex(newIndex) -
                      previous.rowOffsets[row];
                }
              }
            }
            actorMetrics = null;
          }
          layout = key;
          measured = items;
          measuredBadges = badges;
          measuredSources = widget.sourceIds;
        }
        child = actors
            ? grid(actorMetrics!.delegate)
            : GridScrollCorrection(
                correction: correction,
                child: grid(metrics!.delegate),
              );
        return child!;
      },
    );
  }
}
