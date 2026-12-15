import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../data/catalog.dart';
import '../data/catalog_source.dart';
import 'content_tag.dart';

const _titleStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
const _codeStyle = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);
const _dateStyle = TextStyle(fontSize: 12);

enum MovieCardSize { small, medium, large }

final movieCardSizeProvider =
    NotifierProvider<MovieCardSizeController, MovieCardSize>(
      MovieCardSizeController.new,
    );

class MovieCardSizeController extends Notifier<MovieCardSize> {
  @override
  MovieCardSize build() =>
      MovieCardSize.values
          .where(
            (v) =>
                v.name ==
                ref.read(preferencesProvider).getString('movieCardSize'),
          )
          .firstOrNull ??
      MovieCardSize.medium;
  Future<void> select(MovieCardSize value) async {
    if (!await ref
        .read(preferencesProvider)
        .setString('movieCardSize', value.name)) {
      throw StateError('Card size was not saved');
    }
    state = value;
  }
}

String movieHistoryTime(DateTime time) =>
    '浏览于 ${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

bool movieTablet(BuildContext context) =>
    MediaQuery.sizeOf(context).shortestSide >= 600;

/// The same visible fields drive both rendering and grid measurement.
class MovieCardContent {
  const MovieCardContent({
    required this.title,
    this.code,
    this.date,
    this.tags = const [],
    this.history,
  });

  factory MovieCardContent.fromItem(
    CatalogItem item, {
    bool showReleaseDate = true,
    String? source,
    String? history,
  }) => MovieCardContent(
    title: item.displayTitle,
    code: item.movieCode,
    date: showReleaseDate ? item.releaseDate : null,
    tags: [...item.resourceTags, ?source],
    history: history,
  );

  final String title;
  final String? code, date, history;
  final List<String> tags;

  String? get displayCode =>
      code?.trim().toUpperCase() == title.trim().toUpperCase() ? null : code;
}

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
  }) {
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

    double wrapHeight(List<Size> children, double gap, double runGap) {
      var x = 0.0, line = 0.0, height = 0.0;
      for (final child in children) {
        if (x > 0 && x + gap + child.width > cell + .001) {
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
      final metadata = [
        if (content.displayCode?.isNotEmpty ?? false)
          measure(content.displayCode!, _codeStyle),
        if (content.date?.isNotEmpty ?? false)
          measure(content.date!, _dateStyle),
      ];
      final tags = [
        for (final tag in content.tags)
          tagSizes.putIfAbsent(tag, () => _compactTagSize(context, tag, cell)),
      ];
      return cell * 1.25 +
          MovieCardLayout.posterGap +
          measure(content.title, _titleStyle, maxLines: 1).height +
          (metadata.isEmpty
              ? 0
              : MovieCardLayout.metadataGap +
                    wrapHeight(
                      metadata,
                      MovieCardLayout.metadataSpacing,
                      MovieCardLayout.metadataRunSpacing,
                    )) +
          (tags.isEmpty
              ? 0
              : MovieCardLayout.sectionGap +
                    wrapHeight(
                      tags,
                      MovieCardLayout.tagSpacing,
                      MovieCardLayout.tagRunSpacing,
                    )) +
          (content.history?.isNotEmpty != true
              ? 0
              : MovieCardLayout.sectionGap +
                    measure(content.history!, _dateStyle).height);
    }

    setRows(contents.map(contentHeight).toList());
  }
}

/// Actor names and optional source tags share the same row geometry rules.
class ActorGridMetrics extends _CardGridMetrics {
  ActorGridMetrics(
    BuildContext context,
    double width,
    List<CatalogItem> items, {
    required bool showSource,
  }) {
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    columns = ((width - 32) / (112 * scale)).floor().clamp(1, 10);
    spacing = 16;
    cell = math.max(0, (width - 32 - spacing * (columns - 1)) / columns);
    setRows([
      for (final item in items)
        (() {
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
    final column = reverse
        ? metrics.columns - 1 - index % metrics.columns
        : index % metrics.columns;
    return SliverGridGeometry(
      scrollOffset: metrics.offsetForIndex(index),
      crossAxisOffset: column * (metrics.cell + metrics.spacing),
      mainAxisExtent: metrics.rowHeights[index ~/ metrics.columns],
      crossAxisExtent: metrics.cell,
    );
  }

  @override
  double computeMaxScrollOffset(int childCount) => childCount == 0
      ? 0
      : metrics.rowOffsets[(childCount - 1) ~/ metrics.columns + 1] -
            MovieCardLayout.rowGap;
}

/// Shared by remote films, the offline catalog and browsing history.
class MovieCard extends StatelessWidget {
  const MovieCard({
    super.key,
    required this.id,
    required this.content,
    required this.poster,
    required this.onTap,
    this.trailing,
    this.trimPosterBorder = true,
  });
  final String id;
  final MovieCardContent content;
  final Widget poster;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool trimPosterBorder;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) {
      final title = content.title,
          date = content.date,
          history = content.history;
      final displayTags = content.tags;
      final displayCode = content.displayCode;
      final gestures = context
          .findAncestorStateOfType<_MovieCardGesturesState>();
      gestures?.hint();
      return MetaData(
        metaData: _MovieAnchor(context),
        child: Semantics(
          label: [
            title,
            displayCode,
            date,
            ...displayTags,
            history,
          ].whereType<String>().where((v) => v.isNotEmpty).join('，'),
          button: true,
          customSemanticsActions: movieTablet(context) && gestures != null
              ? {
                  const CustomSemanticsAction(label: '增大卡片'): () =>
                      gestures.change(1, _MovieAnchor(context)),
                  const CustomSemanticsAction(label: '缩小卡片'): () =>
                      gestures.change(-1, _MovieAnchor(context)),
                }
              : null,
          child: _MovieReflow(
            child: Material(
              color: context.theme.colors.background,
              child: InkWell(
                onTap: onTap,
                child: Stack(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(
                          aspectRatio: .8,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // Site thumbnails may include a narrow white frame.
                                // Crop only the presentation; cache and viewer keep the original.
                                ClipRect(
                                  child: Transform.scale(
                                    scale: trimPosterBorder ? 1.05 : 1,
                                    child: IgnorePointer(child: poster),
                                  ),
                                ),
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  height: 24,
                                  child: IgnorePointer(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            context.theme.colors.background
                                                .withValues(alpha: 0),
                                            context.theme.colors.background,
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: MovieCardLayout.posterGap),
                        ExcludeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: _titleStyle.copyWith(
                                  color: context.theme.colors.foreground,
                                ),
                              ),
                              if ((displayCode?.isNotEmpty ?? false) ||
                                  (date?.isNotEmpty ?? false)) ...[
                                const SizedBox(
                                  height: MovieCardLayout.metadataGap,
                                ),
                                Wrap(
                                  spacing: MovieCardLayout.metadataSpacing,
                                  runSpacing:
                                      MovieCardLayout.metadataRunSpacing,
                                  children: [
                                    if (displayCode?.isNotEmpty ?? false)
                                      Text(
                                        displayCode!,
                                        style: _codeStyle.copyWith(
                                          color: context
                                              .theme
                                              .colors
                                              .mutedForeground,
                                        ),
                                      ),
                                    if (date?.isNotEmpty ?? false)
                                      Text(
                                        date!,
                                        style: _dateStyle.copyWith(
                                          color: context
                                              .theme
                                              .colors
                                              .mutedForeground,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                              if (displayTags.isNotEmpty) ...[
                                const SizedBox(
                                  height: MovieCardLayout.sectionGap,
                                ),
                                Wrap(
                                  spacing: MovieCardLayout.tagSpacing,
                                  runSpacing: MovieCardLayout.tagRunSpacing,
                                  children: [
                                    for (final tag in displayTags)
                                      ContentTag.resource(
                                        label: tag,
                                        compact: true,
                                      ),
                                  ],
                                ),
                              ],
                              if (history?.isNotEmpty ?? false) ...[
                                const SizedBox(
                                  height: MovieCardLayout.sectionGap,
                                ),
                                Text(
                                  history!,
                                  style: TextStyle(
                                    color: context.theme.colors.mutedForeground,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (trailing != null)
                      Positioned(
                        top: 2,
                        right: 2,
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            iconButtonTheme: IconButtonThemeData(
                              style: IconButton.styleFrom(
                                foregroundColor:
                                    context.theme.colors.foreground,
                                backgroundColor:
                                    context.theme.colors.background,
                              ),
                            ),
                          ),
                          child: trailing!,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MovieAnchor {
  _MovieAnchor(this.context);
  final BuildContext context;
}

_MovieAnchor? _hitMovie(PointerDownEvent event) {
  final hit = HitTestResult();
  WidgetsBinding.instance.hitTestInView(hit, event.position, event.viewId);
  return hit.path
      .map((entry) => entry.target)
      .whereType<RenderMetaData>()
      .map((target) => target.metaData)
      .whereType<_MovieAnchor>()
      .firstOrNull;
}

// A second finger cancels card taps; a single finger still belongs to scrolling.
class _MoviePinchRecognizer extends OneSequenceGestureRecognizer {
  final starts = <int, Offset>{};
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _hitMovie(event) != null && super.isPointerAllowed(event);
  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer);
    starts[event.pointer] = event.position;
    if (starts.length == 2) resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent &&
        starts.length == 1 &&
        (event.position - starts[event.pointer]!).distance > kTouchSlop) {
      resolve(GestureDisposition.rejected);
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (starts.length == 1) resolve(GestureDisposition.rejected);
      starts.remove(event.pointer);
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void rejectGesture(int pointer) {
    resolvePointer(pointer, GestureDisposition.rejected);
    starts.remove(pointer);
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    starts.clear();
  }

  @override
  String get debugDescription => 'movie card pinch';
}

class _MovieReflow extends StatefulWidget {
  const _MovieReflow({required this.child});
  final Widget child;
  @override
  State<_MovieReflow> createState() => _MovieReflowState();
}

class _MovieReflowState extends State<_MovieReflow>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Rect? previous;
  Size? layoutSize;
  double previousScroll = 0;
  Offset delta = Offset.zero;
  double xScale = 1, yScale = 1;
  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (layoutSize != constraints.biggest) {
        layoutSize = constraints.biggest;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final box = context.findRenderObject();
          if (box is! RenderBox || !box.attached) return;
          final current = box.localToGlobal(Offset.zero) & box.size;
          final scroll = Scrollable.maybeOf(context)?.position.pixels ?? 0;
          final old = previous?.shift(Offset(0, previousScroll - scroll));
          previous = current;
          previousScroll = scroll;
          if (old == null ||
              old.isEmpty ||
              !old.isFinite ||
              !current.isFinite ||
              current.isEmpty ||
              MediaQuery.disableAnimationsOf(context)) {
            return;
          }
          delta = old.topLeft - current.topLeft;
          xScale = old.width / current.width;
          yScale = old.height / current.height;
          animation.forward(from: 0);
        });
      }
      return AnimatedBuilder(
        animation: animation,
        child: widget.child,
        builder: (context, child) {
          final t = 1 - Curves.easeOutCubic.transform(animation.value);
          return Transform(
            alignment: Alignment.topLeft,
            transform: Matrix4.identity()
              ..translateByDouble(delta.dx * t, delta.dy * t, 0, 1)
              ..scaleByDouble(1 + (xScale - 1) * t, 1 + (yScale - 1) * t, 1, 1),
            child: child,
          );
        },
      );
    },
  );
}

/// Raw multi-touch observes only card hits; it does not compete with image zoom.
class MovieCardGestures extends ConsumerStatefulWidget {
  const MovieCardGestures({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<MovieCardGestures> createState() => _MovieCardGesturesState();
}

class _MovieCardGesturesState extends ConsumerState<MovieCardGestures> {
  final points = <int, Offset>{};
  _MovieAnchor? anchor;
  ScrollHoldController? hold;
  double? distance;
  bool changed = false, saving = false;
  bool hinted = false;

  void hint() {
    if (hinted || !movieTablet(context)) return;
    hinted = true;
    final preferences = ref.read(preferencesProvider);
    if (preferences.getBool('movieCardGestureHint') == true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      showMessage('双指张开或捏合，调整卡片大小');
      try {
        await preferences.setBool('movieCardGestureHint', true);
      } catch (_) {
        /* A hint must not interrupt browsing. */
      }
    });
  }

  void down(PointerDownEvent event) {
    if (!movieTablet(context) || saving) return;
    if (points.isEmpty) {
      final hit = HitTestResult();
      WidgetsBinding.instance.hitTestInView(hit, event.position, event.viewId);
      anchor = hit.path
          .map((entry) => entry.target)
          .whereType<RenderMetaData>()
          .map((target) => target.metaData)
          .whereType<_MovieAnchor>()
          .firstOrNull;
      changed = false;
    }
    if (anchor == null) return;
    if (points.isNotEmpty && _hitMovie(event) == null) {
      changed = true;
      return;
    }
    points[event.pointer] = event.position;
    if (points.length == 2) {
      distance = (points.values.first - points.values.last).distance;
      final scroll = Scrollable.maybeOf(anchor!.context);
      hold = scroll?.position.hold(() {});
    } else if (points.length > 2) {
      changed = true;
    }
  }

  void move(PointerMoveEvent event) {
    if (!points.containsKey(event.pointer)) return;
    points[event.pointer] = event.position;
    if (points.length != 2 || changed || distance == null || distance! < 24) {
      return;
    }
    final scale =
        (points.values.first - points.values.last).distance / distance!;
    if (scale > 1.22 || scale < .82) {
      changed = true;
      unawaited(change(scale > 1.22 ? 1 : -1, anchor));
    }
  }

  Future<void> change(int step, _MovieAnchor? target) async {
    if (saving) return;
    final size = ref.read(movieCardSizeProvider);
    final index = (size.index + step).clamp(0, 2);
    if (index == size.index) return;
    final source = target?.context;
    final scroll = source != null && source.mounted
        ? Scrollable.maybeOf(source)
        : null;
    final box = source != null && source.mounted
        ? source.findRenderObject()
        : null;
    final before = box is RenderBox && box.attached
        ? box.localToGlobal(Offset.zero).dy
        : null;
    saving = true;
    try {
      await ref
          .read(movieCardSizeProvider.notifier)
          .select(MovieCardSize.values[index]);
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            source == null ||
            !source.mounted ||
            before == null ||
            scroll == null ||
            !scroll.mounted) {
          return;
        }
        final after = source.findRenderObject();
        if (after is RenderBox && after.attached) {
          final delta = after.localToGlobal(Offset.zero).dy - before;
          final position = scroll.position;
          position.jumpTo(
            (position.pixels + delta).clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            ),
          );
        }
      });
      showMessage(switch (index) {
        0 => '小卡片',
        1 => '中卡片',
        _ => '大卡片',
      });
    } catch (_) {
      if (mounted) showMessage('卡片大小未保存，请重试');
    } finally {
      saving = false;
    }
  }

  String? message;
  Timer? timer;
  void showMessage(String value) {
    timer?.cancel();
    setState(() => message = value);
    timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => message = null);
    });
  }

  void up(PointerEvent event) {
    points.remove(event.pointer);
    if (points.length < 2) {
      hold?.cancel();
      hold = null;
      distance = null;
    }
    if (points.isEmpty) anchor = null;
  }

  @override
  void dispose() {
    timer?.cancel();
    hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: {
      _MoviePinchRecognizer:
          GestureRecognizerFactoryWithHandlers<_MoviePinchRecognizer>(
            _MoviePinchRecognizer.new,
            (_) {},
          ),
    },
    child: Listener(
      onPointerDown: down,
      onPointerMove: move,
      onPointerUp: up,
      onPointerCancel: up,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (message != null)
            Positioned(
              bottom: 80,
              left: 24,
              right: 24,
              child: IgnorePointer(
                child: Center(
                  child: Material(
                    color: const Color(0xff26262b),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        message!,
                        style: const TextStyle(color: Colors.white),
                        semanticsLabel: message,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
