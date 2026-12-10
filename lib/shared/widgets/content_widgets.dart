import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/catalog.dart';
import '../state/app_state.dart';
import '../state/feed_controller.dart';
import 'catalog_image.dart';
import 'movie_cards.dart';
import 'scroll_to_top.dart';
import 'content_tag.dart';
import 'app_menu.dart';
import '../../features/forum/forum_images.dart';
import '../../features/profile/profile_repository.dart';
import '../../features/library/movie_date_groups.dart';

abstract final class AppLayout {
  static const splitWidth = 840.0;
  static bool useSplit(BuildContext context, double width) =>
      width >=
      splitWidth * math.max(1, MediaQuery.textScalerOf(context).scale(14) / 14);
}

class ModuleHeader extends StatelessWidget {
  const ModuleHeader({
    super.key,
    required this.tabs,
    this.controller,
    this.leading,
    this.onTabTap,
    this.onSearch,
  });
  final List<String> tabs;
  final TabController? controller;
  final Widget? leading;
  final ValueChanged<int>? onTabTap;
  final VoidCallback? onSearch;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    child: Row(
      children: [
        // Match the search slot so the tabs center on the whole header.
        SizedBox(width: 56, child: leading),
        Expanded(
          child: TabBar(
            controller: controller,
            onTap: onTabTap,
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            tabs: [for (final tab in tabs) Tab(text: tab)],
          ),
        ),
        SizedBox(
          width: 56,
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              tooltip: '搜索',
              onPressed: onSearch ?? () => context.push('/search'),
              icon: const Icon(
                FLucideIcons.search,
                size: 24,
                semanticLabel: '搜索',
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class StatusView extends StatelessWidget {
  const StatusView({
    super.key,
    required this.message,
    this.action,
    this.onAction,
  });
  final String message;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          FLucideIcons.layers,
          size: 28,
          color: context.theme.colors.mutedForeground,
        ),
        const SizedBox(height: 16),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: context.theme.colors.mutedForeground,
            height: 1.7,
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: 16),
          FButton(variant: .outline, onPress: onAction, child: Text(action!)),
        ],
      ],
    ),
  );
}

void openItem(BuildContext context, CatalogItem item) {
  FocusManager.instance.primaryFocus?.unfocus();
  context.push(
    '${item.kind == ContentKind.post ? '/post' : '/item'}/${item.id}',
  );
}

void openGenre(BuildContext context, CatalogGenre genre) => context.push(
  '/genre/${Uri.encodeComponent(genre.id)}?title=${Uri.encodeQueryComponent(genre.name)}',
);

void openVendor(
  BuildContext context,
  CatalogVendor vendor,
  String role,
) => context.push(
  '/vendor/${Uri.encodeComponent(vendor.id)}?title=${Uri.encodeQueryComponent('$role · ${vendor.name}')}',
);

class ItemCard extends StatelessWidget {
  const ItemCard({
    super.key,
    required this.item,
    this.onTap,
    this.showReleaseDate = true,
  });
  final CatalogItem item;
  final VoidCallback? onTap;
  final bool showReleaseDate;
  @override
  Widget build(BuildContext context) {
    final actor = item.kind == ContentKind.actress;
    if (!actor) {
      return MovieCard(
        id: item.id,
        title: item.displayTitle,
        code: item.movieCode,
        date: item.releaseDate,
        tags: item.resourceTags,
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
                    child: image(),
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

class ItemGrid extends StatelessWidget {
  const ItemGrid({super.key, required this.items, this.showReleaseDate = true});
  final List<CatalogItem> items;
  final bool showReleaseDate;
  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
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
              showReleaseDate: showReleaseDate,
            ),
            childCount: items.length,
          ),
          gridDelegate: delegate,
        ),
      );
      if (actors) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final columns =
            ((constraints.crossAxisExtent - 32) / (112 * math.max(1, scale)))
                .floor()
                .clamp(1, 10);
        return grid(
          SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
            mainAxisExtent: 90 + 44 * scale,
          ),
        );
      }
      return Consumer(
        builder: (context, ref, _) => grid(
          MovieGridMetrics(
            context,
            constraints.crossAxisExtent,
            movieTablet(context)
                ? ref.watch(movieCardSizeProvider)
                : MovieCardSize.medium,
            hasCode: items.any((item) => item.movieCode?.isNotEmpty ?? false),
            hasDate: items.any((item) => item.releaseDate?.isNotEmpty ?? false),
            hasTags: items.any((item) => item.resourceTags.isNotEmpty),
          ).delegate,
        ),
      );
    },
  );
}

class ContentFeed extends ConsumerStatefulWidget {
  const ContentFeed({
    super.key,
    required this.query,
    this.onPost,
    this.selectedId,
    this.headerSlivers = const [],
    this.movieControls,
    this.onFirstPage,
    this.onRefresh,
    this.initialPage,
    this.initialError,
    this.emptyMessage = '这里还没有内容\n试试其他关键词吧',
    this.submission = 0,
    this.groupMoviesByDate = false,
    this.initialMovieRange = MovieRange.all,
  });
  final FeedQuery query;
  final bool groupMoviesByDate;
  final MovieRange initialMovieRange;
  final ValueChanged<CatalogItem>? onPost;
  final String? selectedId;
  final List<Widget> headerSlivers;
  final Widget? movieControls;
  final ValueChanged<List<CatalogItem>>? onFirstPage;
  final Future<void> Function()? onRefresh;
  final ContentPage? initialPage;
  final Object? initialError;
  final String emptyMessage;
  final int submission;
  @override
  ConsumerState<ContentFeed> createState() => _ContentFeedState();
}

class _ContentFeedState extends ConsumerState<ContentFeed>
    with AutomaticKeepAliveClientMixin {
  late FeedController feed;
  late MovieRange movieRange;
  int rangeRevision = 0;

  FeedQuery get currentQuery => widget.query.kind != ContentKind.movie
      ? widget.query
      : FeedQuery(
          widget.query.kind,
          keyword: widget.query.keyword,
          filter: widget.query.filter,
          board: widget.query.board,
          order: widget.query.order,
          pinnedOnly: widget.query.pinnedOnly,
          movieRange: movieRange,
        );
  @override
  void didUpdateWidget(ContentFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query.kind == ContentKind.post &&
        (oldWidget.query.keyword != widget.query.keyword ||
            oldWidget.submission != widget.submission)) {
      final previous = ContentPage(List.of(feed.items), null);
      feed.dispose();
      feed = FeedController(
        ref.read(catalogProvider),
        widget.query,
        initialPage: previous,
      )..restore();
    }
  }

  @override
  void initState() {
    super.initState();
    movieRange = widget.query.kind == ContentKind.movie
        ? ref.read(movieRangeProvider)
        : MovieRange.all;
    final useInitial =
        widget.query.kind != ContentKind.movie ||
        movieRange == widget.initialMovieRange;
    feed = FeedController(
      ref.read(catalogProvider),
      currentQuery,
      onFirstPage: widget.onFirstPage,
      initialPage: useInitial ? widget.initialPage : null,
      initialError: useInitial ? widget.initialError : null,
    );
    if (!useInitial ||
        (widget.initialPage == null && widget.initialError == null)) {
      feed.restore();
    }
  }

  @override
  bool get wantKeepAlive => true;
  @override
  void dispose() {
    feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.query.kind == ContentKind.movie) {
      final selected = ref.watch(movieRangeProvider);
      // Cached search tabs defer new requests until the tab becomes visible.
      if (TickerMode.valuesOf(context).enabled && movieRange != selected) {
        movieRange = selected;
        rangeRevision++;
        feed.dispose();
        feed = FeedController(
          ref.read(catalogProvider),
          currentQuery,
          onFirstPage: widget.onFirstPage,
        )..restore();
      }
    }
    final list = ScrollToTop(
      key: ValueKey(movieRange),
      child: ListenableBuilder(
        listenable: feed,
        builder: (context, _) => RefreshIndicator(
          onRefresh: () async {
            await Future.wait([
              feed.refresh(),
              if (widget.onRefresh != null) widget.onRefresh!(),
            ]);
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (TickerMode.valuesOf(context).enabled &&
                  notification.depth == 0 &&
                  notification.metrics.extentAfter < 240 &&
                  feed.error == null) {
                feed.loadMore();
              }
              return false;
            },
            child: CustomScrollView(
              key: PageStorageKey((
                widget.key ?? widget.query.kind,
                rangeRevision,
              )),
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                ...widget.headerSlivers,
                if (widget.query.kind == ContentKind.movie)
                  SliverToBoxAdapter(
                    child: widget.movieControls ?? const MovieRangeSelect(),
                  ),
                if (feed.items.isNotEmpty)
                  if (widget.query.kind == ContentKind.post)
                    SliverList.builder(
                      itemCount: feed.items.length,
                      itemBuilder: (context, index) => PostTile(
                        item: feed.items[index],
                        selected: widget.selectedId == feed.items[index].id,
                        onTap: () {
                          if (widget.onPost != null) {
                            widget.onPost!(feed.items[index]);
                          } else {
                            openItem(context, feed.items[index]);
                          }
                        },
                      ),
                    )
                  else if (widget.groupMoviesByDate)
                    MovieDateGroups(items: feed.items)
                  else
                    ItemGrid(items: feed.items),
                SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 24, 0, 40),
                      child: feed.loading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : feed.error != null
                          ? StatusView(
                              message:
                                  '${feed.error is CatalogFailure ? (feed.error as CatalogFailure).message : '暂时无法加载，已有内容已保留'}${widget.query.keyword.isNotEmpty && feed.items.isNotEmpty ? '\n仍显示上次结果' : ''}',
                              action: feed.error.toString().contains('登录')
                                  ? '登录'
                                  : '重试',
                              onAction: feed.error.toString().contains('登录')
                                  ? () => context.push('/me/login')
                                  : feed.retry,
                            )
                          : feed.items.isEmpty
                          ? StatusView(message: widget.emptyMessage)
                          : feed.nextPage == null
                          ? Text(
                              '已经到底了',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.theme.colors.mutedForeground,
                              ),
                            )
                          : FButton(
                              variant: .ghost,
                              onPress: feed.loadMore,
                              child: const Text('加载更多'),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return widget.query.kind == ContentKind.post
        ? PostListSurface(child: list)
        : list;
  }
}

class MovieRangeSelect extends ConsumerWidget {
  const MovieRangeSelect({super.key, this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context, WidgetRef ref) => compact
      ? select(context, ref)
      : Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: select(context, ref),
          ),
        );

  Widget select(BuildContext context, WidgetRef ref) =>
      AppMenuSelect<MovieRange>(
        label: '影片资源范围',
        value: ref.watch(movieRangeProvider),
        outlined: false,
        options: const [(MovieRange.all, '全部影片'), (MovieRange.magnet, '已有磁力')],
        onChanged: (value) async {
          try {
            await ref.read(movieRangeProvider.notifier).select(value);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('影片范围未保存，请重试')));
            }
          }
        },
      );
}

class PostListSurface extends StatelessWidget {
  const PostListSurface({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ScrollToTop(
    child: ColoredBox(
      color: Color.lerp(
        context.theme.colors.background,
        context.theme.colors.muted,
        .5,
      )!,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: child,
        ),
      ),
    ),
  );
}

class PostTile extends ConsumerWidget {
  const PostTile({
    super.key,
    required this.item,
    this.selected = false,
    this.showBoard = true,
    this.showPostDetails = true,
    this.onTap,
    this.metadata,
    this.trailing,
    this.collectedAt,
  });
  final CatalogItem item;
  final bool selected;
  final bool showBoard;
  final bool showPostDetails;
  final VoidCallback? onTap;
  final String? metadata;
  final Widget? trailing;
  final String? collectedAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(
      browsingProvider('post')
          .select((history) => history.value?.contains(item.id) ?? false),
    );
    final colors = context.theme.colors;
    final parts = item.subtitle.split(' · ');
    final byline = item.isRemotePost && parts.firstOrNull == item.board?.label
        ? parts.skip(1).toList()
        : parts;
    // Older favorite summaries store a source label, not an author.
    final sourceOnly = item.isRemotePost && item.subtitle == '站内帖子收藏';
    final author = showPostDetails && metadata == null && !sourceOnly
        ? byline.firstOrNull ?? ''
        : '';
    final time = byline.skip(1).join(' · ');
    final details = [
      metadata ?? (showPostDetails ? time : ''),
      if (collectedAt != null) '收藏于 $collectedAt',
    ].where((value) => value.isNotEmpty).join(' · ');
    final reply = showPostDetails
        ? item.tags
              .where((tag) => tag.startsWith('回复 ') || tag.contains('条回复'))
              .firstOrNull
        : null;
    final count = reply?.replaceFirst('回复 ', '').replaceFirst(' 条回复', '');
    final totalImages = showPostDetails ? item.images.length : 0;
    final radius = BorderRadius.circular(16);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Material(
        color: selected
            ? Color.lerp(colors.card, colors.primary, .055)
            : colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected
                ? colors.primary
                : colors.border.withValues(alpha: .65),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap ?? () => openItem(context, item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                    color: read ? colors.mutedForeground : colors.foreground,
                  ),
                ),
                if (totalImages > 0) ...[
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final n = totalImages.clamp(1, 3);
                      final width = math.min(
                        170.0,
                        (constraints.maxWidth - 12) / 3,
                      );
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < n; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            SizedBox(
                              width: width,
                              height: width / 1.25,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: ForumImageView(
                                  image: item.images[i],
                                  referer: item.pageUrl!,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                  if (totalImages > 3)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '还有 ${totalImages - 3} 张图片',
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ),
                ],
                if (showPostDetails && showBoard && item.board != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    item.board!.label,
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
                if (author.isNotEmpty ||
                    (showPostDetails && item.authorAvatarUrl != null) ||
                    details.isNotEmpty ||
                    count != null ||
                    trailing != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (author.isNotEmpty ||
                          (showPostDetails &&
                              metadata == null &&
                              item.authorAvatarUrl != null)) ...[
                        ForumAvatar(
                          name: author.isEmpty ? '帖子作者' : author,
                          url: item.authorAvatarUrl,
                          referer: item.pageUrl ?? '',
                          size: 24,
                          onTap: item.isRemotePost && item.authorId != null
                              ? () => context.push(
                                  '/space/javbus:user:${item.authorId}',
                                )
                              : null,
                        ),
                        const SizedBox(width: 2),
                      ],
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              if (author.isNotEmpty) TextSpan(text: author),
                              if (author.isNotEmpty && details.isNotEmpty)
                                const TextSpan(text: ' · '),
                              if (details.isNotEmpty) TextSpan(text: details),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ),
                      if (count != null) ...[
                        const SizedBox(width: 12),
                        Semantics(
                          label: '回复 $count',
                          child: ExcludeSemantics(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  FLucideIcons.messageCircle,
                                  size: 15,
                                  color: colors.mutedForeground,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  count,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      ?trailing,
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class FavoriteButton extends ConsumerStatefulWidget {
  const FavoriteButton({super.key, required this.id, this.item});
  final String id;
  final CatalogItem? item;
  @override
  ConsumerState<FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends ConsumerState<FavoriteButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(favoritesProvider);
    final selected =
        !favorites.isLoading &&
        (favorites.asData?.value.contains(widget.id) ?? false);
    return IconButton(
      tooltip: busy
          ? '正在保存收藏'
          : selected
          ? '取消收藏'
          : '收藏',
      onPressed: busy || favorites.isLoading
          ? null
          : () async {
              setState(() => busy = true);
              try {
                if (favorites.hasError) {
                  await ref.read(favoritesProvider.notifier).refresh();
                } else {
                  await ref
                      .read(favoritesProvider.notifier)
                      .toggle(widget.id, item: widget.item, value: !selected);
                }
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        error is CatalogFailure ? error.message : '收藏未保存，请重试',
                      ),
                    ),
                  );
                }
              } finally {
                if (mounted) setState(() => busy = false);
              }
            },
      icon: busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              selected ? Icons.favorite : Icons.favorite_border,
              semanticLabel: selected ? '取消收藏' : '收藏',
              color: selected ? context.theme.colors.primary : null,
              size: 24,
            ),
    );
  }
}
