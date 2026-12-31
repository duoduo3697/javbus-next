import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../data/catalog.dart';
import '../data/catalog_source.dart';
import 'content_tag.dart';
import 'card_affordances.dart';
export 'card_affordances.dart';

part 'movie_grid_metrics.dart';
part 'movie_card_gestures.dart';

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

String movieHistoryTime(DateTime time, {bool compact = false}) {
  final year = compact && time.year == DateTime.now().year
      ? ''
      : '${time.year}-';
  return '浏览于 $year${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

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
    this.rank,
    this.hasAction = false,
  });

  factory MovieCardContent.fromItem(
    CatalogItem item, {
    bool showReleaseDate = true,
    String? source,
    String? history,
    int? rank,
    bool hasAction = false,
  }) => MovieCardContent(
    title: item.displayTitle,
    code: item.movieCode,
    date: showReleaseDate ? item.releaseDate : null,
    tags: [...item.resourceTags, ?source],
    history: history,
    rank: rank,
    hasAction: hasAction,
  );

  final String title;
  final String? code, date, history;
  final List<String> tags;
  final int? rank;
  final bool hasAction;

  double textWidth(double cell) =>
      math.max(0, cell - (hasAction ? CardAffordance.actionExtent : 0));

  bool sameLayout(MovieCardContent other) =>
      title == other.title &&
      code == other.code &&
      date == other.date &&
      history == other.history &&
      rank == other.rank &&
      hasAction == other.hasAction &&
      listEquals(tags, other.tags);

  String? get displayCode =>
      code?.trim().toUpperCase() == title.trim().toUpperCase() ? null : code;
}

/// Shared by remote films, the offline catalog and browsing history.
class MovieCard extends StatelessWidget {
  const MovieCard({
    super.key,
    required this.id,
    required this.content,
    required this.poster,
    required this.onTap,
    this.onLongPress,
    this.metadataAction,
    this.trimPosterBorder = true,
    this.selected,
    this.enabled = true,
  });
  final String id;
  final MovieCardContent content;
  final Widget poster;
  final VoidCallback? onTap, onLongPress;
  final Widget? metadataAction;
  final bool trimPosterBorder, enabled;
  final bool? selected;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) {
      final colors = context.theme.colors;
      final gestures = context
          .findAncestorStateOfType<_MovieCardGesturesState>();
      gestures?.hint();
      Widget title = Text(
        content.title,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: _titleStyle.copyWith(color: colors.foreground),
      );
      if (content.rank case final rank?) {
        title = Row(
          children: [
            Text(
              '$rank',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: rank <= 3 ? colors.primary : colors.mutedForeground,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(child: title),
          ],
        );
      }
      return MetaData(
        metaData: _MovieAnchor(context),
        child: Semantics(
          explicitChildNodes: true,
          onTap: enabled ? onTap : null,
          onLongPress: enabled ? onLongPress : null,
          label: [
            if (content.rank != null) '第 ${content.rank} 名',
            content.title,
            content.displayCode,
            content.date,
            ...content.tags,
            content.history,
          ].whereType<String>().where((v) => v.isNotEmpty).join('，'),
          button: true,
          selected: selected,
          enabled: enabled,
          customSemanticsActions: movieTablet(context) && gestures != null
              ? {
                  const CustomSemanticsAction(label: '增大卡片'): () =>
                      gestures.change(1, _MovieAnchor(context)),
                  const CustomSemanticsAction(label: '缩小卡片'): () =>
                      gestures.change(-1, _MovieAnchor(context)),
                }
              : null,
          child: _MovieReflow(
            child: LayoutBuilder(
              builder: (context, constraints) => Material(
                color: colors.background,
                child: InkWell(
                  excludeFromSemantics: true,
                  onTap: enabled ? onTap : null,
                  onLongPress: enabled ? onLongPress : null,
                  borderRadius: BorderRadius.circular(
                    CardAffordance.posterRadius,
                  ),
                  child: Stack(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio: .8,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                CardAffordance.posterRadius,
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  ClipRect(
                                    child: Transform.scale(
                                      scale: trimPosterBorder ? 1.05 : 1,
                                      child: IgnorePointer(
                                        child: Opacity(
                                          opacity: enabled ? 1 : .36,
                                          child: poster,
                                        ),
                                      ),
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
                                              colors.background.withValues(
                                                alpha: 0,
                                              ),
                                              colors.background,
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (selected == true)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: DecoratedBox(
                                          key: ValueKey(
                                            'card-selection-border-$id',
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border.all(
                                              color: colors.primary,
                                              width: CardAffordance
                                                  .selectionBorder,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              CardAffordance.posterRadius,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (selected != null && enabled)
                                    Positioned(
                                      top: 10,
                                      right: 10,
                                      child: CardSelectionMark(
                                        selected: selected!,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: MovieCardLayout.posterGap),
                          ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: CardAffordance.metadataMinHeight,
                            ),
                            child: Padding(
                              padding: EdgeInsets.only(
                                right: content.hasAction
                                    ? CardAffordance.actionExtent
                                    : 0,
                              ),
                              child: ExcludeSemantics(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    title,
                                    if (content.displayCode?.isNotEmpty ==
                                            true ||
                                        content.date?.isNotEmpty == true) ...[
                                      const SizedBox(
                                        height: MovieCardLayout.metadataGap,
                                      ),
                                      Wrap(
                                        spacing:
                                            MovieCardLayout.metadataSpacing,
                                        runSpacing:
                                            MovieCardLayout.metadataRunSpacing,
                                        children: [
                                          if (content.displayCode?.isNotEmpty ==
                                              true)
                                            Text(
                                              content.displayCode!,
                                              style: _codeStyle.copyWith(
                                                color: colors.mutedForeground,
                                              ),
                                            ),
                                          if (content.date?.isNotEmpty == true)
                                            Text(
                                              content.date!,
                                              style: _dateStyle.copyWith(
                                                color: colors.mutedForeground,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                    if (content.tags.isNotEmpty) ...[
                                      const SizedBox(
                                        height: MovieCardLayout.sectionGap,
                                      ),
                                      Wrap(
                                        spacing: MovieCardLayout.tagSpacing,
                                        runSpacing:
                                            MovieCardLayout.tagRunSpacing,
                                        children: [
                                          for (final tag in content.tags)
                                            ContentTag.resource(
                                              label: tag,
                                              compact: true,
                                            ),
                                        ],
                                      ),
                                    ],
                                    if (content.history?.isNotEmpty ==
                                        true) ...[
                                      const SizedBox(
                                        height: MovieCardLayout.sectionGap,
                                      ),
                                      Text(
                                        content.history!,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colors.mutedForeground,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (metadataAction != null && selected == null)
                        Positioned(
                          top:
                              constraints.maxWidth * 1.25 +
                              MovieCardLayout.posterGap,
                          right: 0,
                          child: SizedBox.square(
                            dimension: CardAffordance.actionExtent,
                            child: metadataAction!,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
