part of 'content_widgets.dart';

class ContentFeed extends ConsumerStatefulWidget {
  const ContentFeed({
    super.key,
    required this.query,
    this.controller,
    this.errorView,
    this.onPost,
    this.selectedId,
    this.headerSlivers = const [],
    this.movieControls,
    this.onFirstPage,
    this.onRefresh,
    this.refreshFirst,
    this.initialPage,
    this.initialError,
    this.emptyMessage = '暂无内容',
    this.groupMoviesByDate = false,
    this.initialMovieRange = MovieRange.all,
    this.fixedMovieRange,
    this.showRank = false,
  });
  final FeedQuery query;

  /// A search may share a non-movie feed with its overview. The caller owns it.
  final FeedController? controller;
  final Widget Function(Object error)? errorView;
  final bool groupMoviesByDate;
  final MovieRange initialMovieRange;
  final MovieRange? fixedMovieRange;
  final bool showRank;
  final ValueChanged<CatalogItem>? onPost;
  final String? selectedId;
  final List<Widget> headerSlivers;
  final Widget? movieControls;
  final ValueChanged<List<CatalogItem>>? onFirstPage;
  final Future<void> Function()? onRefresh;
  final Future<ContentPage?> Function(MovieRange)? refreshFirst;
  final ContentPage? initialPage;
  final Object? initialError;
  final String emptyMessage;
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
          movieSource: widget.query.movieSource,
        );
  @override
  void didUpdateWidget(ContentFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == oldWidget.controller) return;
    if (oldWidget.controller == null) feed.dispose();
    _initializeFeed();
  }

  @override
  void initState() {
    super.initState();
    _initializeFeed();
  }

  void _initializeFeed() {
    movieRange = widget.query.kind == ContentKind.movie
        ? widget.fixedMovieRange ?? ref.read(movieRangeProvider)
        : MovieRange.all;
    if (widget.controller != null) {
      assert(
        identical(widget.query, widget.controller!.query) &&
            widget.query.kind != ContentKind.movie,
      );
      feed = widget.controller!;
      return;
    }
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
    if (widget.controller == null) feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.query.kind == ContentKind.movie) {
      final MovieRange selected =
          widget.fixedMovieRange ?? ref.watch<MovieRange>(movieRangeProvider);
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
        builder: (context, _) {
          final atEnd =
              !feed.loading &&
              feed.error == null &&
              feed.nextPage == null &&
              feed.items.isNotEmpty;
          return ReadFailureBoundary(
            error: feed.loading || widget.errorView != null ? null : feed.error,
            revision: feed.failureRevision,
            message: readFailureMessage(
              feed.error,
              partial: feed.items.isNotEmpty,
              pagination: feed.failedPagination,
            ),
            onLogin: () => context.push(
              (widget.query.movieSource == MovieSource.fc2 ||
                      (widget.query.filter?.startsWith('javdb:') ?? false))
                  ? '/me/supplement'
                  : '/me/login',
            ),
            child: ReadRetryScroll(
              failedPage: feed.failedPagination,
              loading: feed.loading,
              onRetry: feed.retry,
              child: EndOfListHint(
                message: atEnd ? '已经到底了' : null,
                child: PullRefresh(
                  onRefresh: () async {
                    final first = widget.refreshFirst;
                    if (first != null && feed.error == null) {
                      await feed.refreshWith(first);
                      return;
                    }
                    await Future.wait([
                      feed.error != null ? feed.retry() : feed.refresh(),
                      if (widget.onRefresh != null) widget.onRefresh!(),
                    ]);
                  },
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (TickerMode.valuesOf(context).enabled &&
                          notification.depth == 0 &&
                          notification.metrics.extentAfter < 240 &&
                          (widget.controller == null ||
                              notification is ScrollUpdateNotification ||
                              notification is OverscrollNotification) &&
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
                        if (widget.errorView != null && feed.error != null)
                          SliverToBoxAdapter(
                            child: widget.errorView!(feed.error!),
                          ),
                        if (widget.query.kind == ContentKind.movie)
                          SliverToBoxAdapter(
                            child:
                                widget.movieControls ??
                                const MovieRangeSelect(),
                          ),
                        if (feed.items.isNotEmpty)
                          if (widget.query.kind == ContentKind.post)
                            SliverList.builder(
                              itemCount: feed.items.length,
                              itemBuilder: (context, index) => PostTile(
                                item: feed.items[index],
                                selected:
                                    widget.selectedId == feed.items[index].id,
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
                            ItemGrid(
                              items: feed.items,
                              showRank: widget.showRank,
                              resizeAnchor: const MovieGridAnchor(),
                            ),
                        if (!atEnd)
                          SliverToBoxAdapter(
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  0,
                                  24,
                                  0,
                                  40,
                                ),
                                child: feed.loading
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: ListProgress(strokeWidth: 2),
                                      )
                                    : feed.error != null
                                    ? const SizedBox.shrink()
                                    : feed.items.isEmpty
                                    ? StatusView(message: widget.emptyMessage)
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
            ),
          );
        },
      ),
    );
    return widget.query.kind == ContentKind.post
        ? PostListSurface(child: list)
        : list;
  }
}
