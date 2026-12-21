import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/movie_sources.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../../shared/widgets/app_feedback.dart';
import 'movie_search_controller.dart';

class MovieSearchResults extends StatelessWidget {
  const MovieSearchResults({super.key, required this.search});
  final MovieSearchController search;

  @override
  Widget build(BuildContext context) {
    return ScrollToTop(
      child: ListenableBuilder(
        listenable: search,
        builder: (context, _) {
          final items = search.matches.map((m) => m.display).toList();
          return ReadFailureBoundary(
            error: search.loading ? null : search.failure,
            revision: search.failureRevision,
            message: readFailureMessage(
              search.failure,
              partial: items.isNotEmpty,
              pagination: search.failedPagination,
            ),
            child: ReadRetryScroll(
              failedPage: search.failedPagination,
              loading: search.loading,
              onRetry: search.retryPagination,
              child: RefreshIndicator(
                onRefresh: search.pullRefresh,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (TickerMode.valuesOf(context).enabled &&
                        n.depth == 0 &&
                        (n is ScrollUpdateNotification ||
                            n is OverscrollNotification) &&
                        n.metrics.extentAfter < 240 &&
                        !search.loading &&
                        search.hasMore) {
                      search.loadMore();
                    }
                    return false;
                  },
                  child: CustomScrollView(
                    key: PageStorageKey(key),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (items.isNotEmpty)
                        ItemGrid(
                          preserveVisibleItem: true,
                          items: items,
                          onOpen: (item) => openItem(
                            context,
                            search.preferred(item),
                            sources: MovieSources(search.recordsFor(item)),
                          ),
                        ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 24, 16, 40),
                          child: Column(
                            children: [
                              if (search.loading)
                                const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                              if (!search.loading &&
                                  items.isEmpty &&
                                  !search.hasErrors)
                                const StatusView(message: '没有找到相关影片'),
                              if (!search.loading && search.hasMore)
                                FButton(
                                  variant: .ghost,
                                  onPress: search.loadMore,
                                  child: const Text('加载更多'),
                                ),
                              if (!search.loading &&
                                  !search.hasMore &&
                                  !search.hasErrors &&
                                  items.isNotEmpty)
                                Text(
                                  '已经到底了',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.theme.colors.mutedForeground,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
