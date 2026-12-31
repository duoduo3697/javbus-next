part of 'movie_cards.dart';

/// Shared spacing for online, guest, local, search and history film cards.
abstract final class MovieCardLayout {
  static const rowGap = 12.0;
  static const posterGap = 6.0;
  static const metadataGap = 4.0;
  static const sectionGap = 6.0;
  static const metadataSpacing = 8.0;
  static const metadataRunSpacing = 2.0;
  static const tagSpacing = 5.0;
  static const tagRunSpacing = 4.0;
}

class MovieGridMetrics extends _CardGridMetrics {
  MovieGridMetrics(
    BuildContext context,
    double width,
    MovieCardSize size, {
    required List<MovieCardContent> contents,
    List<String>? ids,
    MovieGridMetrics? previous,
  }) : this.indexed(
         context,
         width,
         size,
         count: contents.length,
         contentAt: (i) => contents[i],
         ids: ids,
         previous: previous,
       );

  MovieGridMetrics.indexed(
    BuildContext context,
    double width,
    MovieCardSize size, {
    required int count,
    required MovieCardContent Function(int) contentAt,
    List<String>? ids,
    MovieGridMetrics? previous,
    int unchanged = 0,
  }) {
    _count = count;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final target =
        (switch (size) {
          MovieCardSize.small => 140.0,
          MovieCardSize.medium => 180.0,
          MovieCardSize.large => 240.0,
        }) *
        scale;
    columns = movieTablet(context)
        ? math.max(1, ((width - 20) / (target + 12)).floor())
        : (width >= 300 * scale ? 2 : 1);
    final available = math.max(0.0, width - 32);
    final shared = math.max(0.0, (available - 12 * (columns - 1)) / columns);
    cell = movieTablet(context) ? math.min(shared, target) : shared;
    spacing = columns > 1 ? (available - cell * columns) / (columns - 1) : 12;

    final measurements = <(String, TextStyle, double, int?), Size>{};
    final tagSizes = <String, Size>{};
    Size measure(String text, TextStyle style, {double? width, int? maxLines}) {
      final key = (text, style, width ?? cell, maxLines);
      final cached = measurements[key];
      if (cached != null) return cached;
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: Theme.of(context).textTheme.bodyMedium?.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: maxLines,
      )..layout(maxWidth: math.max(0, width ?? cell));
      final result = painter.size;
      painter.dispose();
      measurements[key] = result;
      return result;
    }

    double wrapHeight(
      List<Size> children,
      double gap,
      double runGap, {
      double? width,
    }) {
      var x = 0.0, line = 0.0, height = 0.0;
      for (final child in children) {
        if (x > 0 && x + gap + child.width > (width ?? cell) + .001) {
          height += line + runGap;
          x = 0;
          line = 0;
        }
        x += (x == 0 ? 0 : gap) + child.width;
        line = math.max(line, child.height);
      }
      return height + line;
    }

    double contentHeight(MovieCardContent content) {
      final width = content.textWidth(cell);
      Size text(String value, TextStyle style, {int? maxLines}) =>
          measure(value, style, width: width, maxLines: maxLines);
      final metadata = [
        if (content.displayCode?.isNotEmpty ?? false)
          text(content.displayCode!, _codeStyle),
        if (content.date?.isNotEmpty ?? false) text(content.date!, _dateStyle),
      ];
      final tags = [
        for (final tag in content.tags)
          tagSizes.putIfAbsent(
            '$width:$tag',
            () => _compactTagSize(context, tag, width),
          ),
      ];
      final infoHeight =
          text(content.title, _titleStyle, maxLines: 1).height +
          (metadata.isEmpty
              ? 0
              : MovieCardLayout.metadataGap +
                    wrapHeight(
                      metadata,
                      MovieCardLayout.metadataSpacing,
                      MovieCardLayout.metadataRunSpacing,
                      width: width,
                    )) +
          (tags.isEmpty
              ? 0
              : MovieCardLayout.sectionGap +
                    wrapHeight(
                      tags,
                      MovieCardLayout.tagSpacing,
                      MovieCardLayout.tagRunSpacing,
                      width: width,
                    )) +
          (content.history?.isNotEmpty != true
              ? 0
              : MovieCardLayout.sectionGap +
                    text(content.history!, _dateStyle).height);
      return cell * 1.25 +
          MovieCardLayout.posterGap +
          math.max(CardAffordance.metadataMinHeight, infoHeight);
    }

    if (ids == null) {
      final start = _reuseRows(previous, unchanged);
      setRows([
        for (var i = start; i < count; i++) contentHeight(contentAt(i)),
      ]);
      return;
    }
    // A grid can reorder or remove any item. Reuse individual measurements
    // by ID, then regroup the surviving cards into their new rows.
    assert(ids.length == count && unchanged == 0);
    _style = (
      cell,
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
      Theme.of(context).textTheme.bodyMedium,
    );
    final old = previous?._style == _style ? previous?._cards : null;
    final cards = <String, (MovieCardContent, double)>{};
    for (var i = 0; i < count; i++) {
      final content = contentAt(i);
      final saved = old?[ids[i]];
      final height = saved != null && saved.$1.sameLayout(content)
          ? saved.$2
          : contentHeight(content);
      cards[ids[i]] = (content, height);
    }
    _cards = cards;
    setRows([for (final id in ids) cards[id]!.$2]);
  }

  late final int _count;

  int _rowSize(int row) => math.min(columns, _count - row * columns);

  // Project an offset through the fractional item at that point. A date
  // group can end with just one card even on a six-column tablet.
  double remapOffset(MovieGridMetrics old, double y) {
    assert(_count == old._count);
    if (y <= 0) return y;
    if (y >= old.rowOffsets.last - MovieCardLayout.rowGap) {
      return y + rowOffsets.last - old.rowOffsets.last;
    }
    final row = old.rowAt(y);
    final fraction =
        (y - old.rowOffsets[row]) /
        (old.rowHeights[row] + MovieCardLayout.rowGap);
    final item = row * old.columns + fraction * old._rowSize(row);
    final target = item ~/ columns;
    final nextFraction = (item - target * columns) / _rowSize(target);
    return rowOffsets[target] +
        nextFraction * (rowHeights[target] + MovieCardLayout.rowGap);
  }

  Object? _style;
  Map<String, (MovieCardContent, double)>? _cards;
}

/// Actor names and optional source tags share the same row geometry rules.
class ActorGridMetrics extends _CardGridMetrics {
  ActorGridMetrics(
    BuildContext context,
    double width,
    List<CatalogItem> items, {
    required bool showSource,
    bool showRank = false,
    Map<String, String> annotations = const {},
    ActorGridMetrics? previous,
    int unchanged = 0,
  }) {
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    columns = ((width - 32) / (112 * scale)).floor().clamp(1, 10);
    spacing = 16;
    cell = math.max(0, (width - 32 - spacing * (columns - 1)) / columns);
    final start = _reuseRows(previous, unchanged);
    setRows([
      for (var index = start; index < items.length; index++)
        (() {
          final item = items[index];
          double captionHeight(String text) {
            final painter = TextPainter(
              text: TextSpan(
                text: text,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.merge(const TextStyle(fontSize: 12)),
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: cell);
            final height = painter.height;
            painter.dispose();
            return height;
          }

          final painter = TextPainter(
            text: TextSpan(
              text: item.displayTitle,
              style: Theme.of(context).textTheme.bodyMedium?.merge(
                const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 2,
            ellipsis: '…',
          )..layout(maxWidth: cell);
          final height = painter.height;
          painter.dispose();
          return 80 +
              10 +
              height +
              (showRank ? 4 + captionHeight('第 ${index + 1} 名') : 0) +
              (annotations[item.id]?.isNotEmpty == true
                  ? 4 + captionHeight(annotations[item.id]!)
                  : 0) +
              (showSource && catalogSource(item.id) != null
                  ? 4 +
                        _compactTagSize(
                          context,
                          catalogSource(item.id)!,
                          cell,
                        ).height
                  : 0);
        })(),
    ]);
  }
}

Size _compactTagSize(BuildContext context, String text, double width) {
  final painter =
      TextPainter(
        text: TextSpan(
          text: text,
          style: Theme.of(context).textTheme.bodyMedium
              ?.merge(ContentTag.compactTextStyle),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(
        maxWidth: math.max(0, width - ContentTag.compactPadding.horizontal),
      );
  final size = Size(
    painter.width + ContentTag.compactPadding.horizontal,
    painter.height + ContentTag.compactPadding.vertical,
  );
  painter.dispose();
  return size;
}

abstract class _CardGridMetrics {
  // The caller compares the layout inputs and the immutable item prefix.
  // An incomplete row can grow on append, so always measure it again.
  int _reuseRows(_CardGridMetrics? previous, int unchanged) {
    if (previous == null ||
        previous.columns != columns ||
        previous.cell != cell) {
      return 0;
    }
    final count = unchanged ~/ columns;
    rowHeights.addAll(previous.rowHeights.getRange(0, count));
    rowOffsets.addAll(previous.rowOffsets.getRange(1, count + 1));
    return count * columns;
  }

  void setRows(List<double> heights) {
    for (var i = 0; i < heights.length; i += columns) {
      var height = 0.0;
      for (var j = i; j < math.min(i + columns, heights.length); j++) {
        height = math.max(height, heights[j]);
      }
      rowHeights.add(height.ceilToDouble());
      rowOffsets.add(
        rowOffsets.last + rowHeights.last + MovieCardLayout.rowGap,
      );
    }
  }

  late final int columns;
  late final double cell, spacing;
  final rowOffsets = <double>[0];
  final rowHeights = <double>[];

  int rowAt(double offset) {
    var low = 0, high = rowHeights.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (rowOffsets[mid + 1] <= offset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low.clamp(0, math.max(0, rowHeights.length - 1));
  }

  double offsetForIndex(int index) =>
      rowOffsets[(index ~/ columns).clamp(0, rowHeights.length)];
  SliverGridDelegate get delegate => _CardGridDelegate(this);
}

class _CardGridDelegate extends SliverGridDelegateWithFixedCrossAxisCount {
  _CardGridDelegate(this.metrics)
    : super(
        crossAxisCount: metrics.columns,
        crossAxisSpacing: metrics.spacing,
        mainAxisSpacing: MovieCardLayout.rowGap,
      );
  final _CardGridMetrics metrics;
  @override
  SliverGridLayout getLayout(SliverConstraints constraints) => _CardGridLayout(
    metrics,
    axisDirectionIsReversed(constraints.crossAxisDirection),
  );
  @override
  bool shouldRelayout(SliverGridDelegateWithFixedCrossAxisCount oldDelegate) =>
      oldDelegate is! _CardGridDelegate ||
      !identical(metrics, oldDelegate.metrics);
}

class _CardGridLayout extends SliverGridLayout {
  const _CardGridLayout(this.metrics, this.reverse);
  final _CardGridMetrics metrics;
  final bool reverse;
  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) =>
      metrics.rowAt(scrollOffset) * metrics.columns;
  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      (metrics.rowAt(scrollOffset) + 1) * metrics.columns - 1;
  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    // A shrink-wrapped sliver probes one child past the end before the
    // builder reports that it has no more children. It has no measured row.
    final row = index ~/ metrics.columns;
    final column = reverse
        ? metrics.columns - 1 - index % metrics.columns
        : index % metrics.columns;
    return SliverGridGeometry(
      scrollOffset: metrics.offsetForIndex(index),
      crossAxisOffset: column * (metrics.cell + metrics.spacing),
      mainAxisExtent: row < metrics.rowHeights.length
          ? metrics.rowHeights[row]
          : 0,
      crossAxisExtent: metrics.cell,
    );
  }

  @override
  double computeMaxScrollOffset(int childCount) => childCount == 0
      ? 0
      : metrics.rowOffsets[(childCount - 1) ~/ metrics.columns + 1] -
            MovieCardLayout.rowGap;
}
