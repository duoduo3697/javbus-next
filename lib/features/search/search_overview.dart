import 'dart:async';

import '../../shared/widgets/pull_refresh.dart';

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/movie_code.dart';
import '../../shared/data/movie_identity.dart';
import '../../shared/data/movie_sources.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/movie_cards.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../forum/forum_read_repository.dart';
import 'movie_search_results.dart';
import 'search_session.dart';

class SearchFeed extends StatelessWidget {
  const SearchFeed({super.key, required this.session, required this.posts});
  final SearchSession session;
  final bool posts;
  @override
  Widget build(BuildContext context) {
    final feed = posts ? session.posts : session.actors;
    final previous = session.previousPosts;
    return ContentFeed(
      key: ObjectKey(feed),
      query: feed.query,
      controller: feed,
      emptyMessage: posts ? '没有找到相关帖子' : '没有找到相关演员',
      errorView: !posts
          ? null
          : (error) => Column(
              children: [
                _Retry(error: error, onRetry: feed.retry),
                if (previous != null &&
                    previous.keyword != session.keyword &&
                    feed.items.isEmpty &&
                    !feed.failedPagination &&
                    error is! CatalogAccessFailure) ...[
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('上次搜索「${previous.keyword}」'),
                  ),
                  for (final item in previous.items) PostTile(item: item),
                ],
              ],
            ),
    );
  }
}

class SearchOverview extends ConsumerWidget {
  const SearchOverview({
    super.key,
    required this.session,
    required this.select,
  });
  final SearchSession session;
  final ValueChanged<SearchTab> select;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = ref.watch(movieCardSizeProvider);
    return ListenableBuilder(
      listenable: session.updates,
      builder: (context, _) => LayoutBuilder(
        builder: (context, bounds) {
          final movies = session.movies,
              actors = session.actors,
              posts = session.posts;
          final films = [for (final match in movies.matches) match.display];
          final people = actors.items;
          final threads = posts.items;
          final library =
              films.isNotEmpty ||
              people.isNotEmpty ||
              movies.hasErrors ||
              actors.error != null;
          final forum = threads.isNotEmpty || posts.error != null;
          final pending = movies.loading || actors.loading || posts.loading;
          if (!library && !forum) {
            return Center(
              child: pending
                  ? const ListProgress()
                  : const StatusView(message: '没有找到相关内容'),
            );
          }
          // Once only one kind matches, keep its full list mounted even
          // during pagination, refresh or a failed attempt to load more.
          final filmGroup =
              films.isNotEmpty || movies.hasErrors || movies.loading;
          final actorGroup =
              people.isNotEmpty || actors.error != null || actors.loading;
          if (!filmGroup && !actorGroup && threads.isNotEmpty) {
            return SearchFeed(session: session, posts: true);
          }
          if (!forum && !posts.loading) {
            if (!actorGroup && films.isNotEmpty) {
              return MovieSearchResults(key: ObjectKey(movies), search: movies);
            }
            if (!filmGroup && people.isNotEmpty) {
              return SearchFeed(session: session, posts: false);
            }
          }
          final term = session.keyword.toLowerCase();
          final code =
              movieCodeRanges(term)
                  .any((m) => m.start == 0 && m.end == term.length) ||
              films.any(
                (f) =>
                    normalizeMovieCode(f.movieCode ?? '') ==
                    normalizeMovieCode(term),
              );
          final actorFirst =
              !code &&
              people.any((p) => p.displayTitle.toLowerCase().contains(term));
          final split =
              library &&
              forum &&
              AppLayout.useSplit(context, bounds.maxWidth) &&
              movieTablet(context);
          final narrow = code && films.length == 1 && people.isEmpty;
          final scale = math.max(
            1.0,
            MediaQuery.textScalerOf(context).scale(15) / 15,
          );
          Widget column(double width, {bool right = false}) {
            final actorColumns = math.max(
              1,
              ((width - 20) / ((width >= 550 ? 120 : 96) * scale)).floor(),
            );
            final filmColumns = MovieGridMetrics(
              context,
              width,
              size,
              contents: const [],
            ).columns;
            final maxFilms = filmColumns * (split && people.isEmpty ? 2 : 1);
            final maxPosts = split ? 5 : 3;
            final showLibrary = !right, showPosts = right || !split;
            final actorsSection = [
              if (people.isNotEmpty || actors.error != null) ...[
                section(
                  SearchTab.actors,
                  people.length > actorColumns ||
                      actors.error == null && actors.nextPage != null,
                ),
                if (people.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final actor in people.take(
                              math.max(actorColumns * 2, 10),
                            ))
                              SizedBox(
                                width: (width - 20) / actorColumns,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  child: ItemCard(item: actor),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (actors.error != null)
                  SliverToBoxAdapter(
                    child: _Retry(error: actors.error!, onRetry: actors.retry),
                  ),
              ],
            ];
            return ScrollToTop(
              child: PullRefresh(
                onRefresh: () =>
                    session.refresh(library: showLibrary, forum: showPosts),
                child: CustomScrollView(
                  key: PageStorageKey((session, right, split)),
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (showLibrary) ...[
                      if (actorFirst) ...actorsSection,
                      if (films.isNotEmpty || movies.hasErrors) ...[
                        section(
                          SearchTab.movies,
                          films.length > maxFilms || movies.hasMore,
                        ),
                        if (films.isNotEmpty)
                          ItemGrid(
                            items: films.take(maxFilms).toList(),
                            showReleaseDate: false,
                            preserveVisibleItem: true,
                            onOpen: (item) => openItem(
                              context,
                              movies.preferred(item),
                              sources: MovieSources(movies.recordsFor(item)),
                            ),
                          ),
                        if (movies.failure != null)
                          SliverToBoxAdapter(
                            child: _Retry(
                              error: movies.failure!,
                              onRetry: movies.retry,
                            ),
                          ),
                      ],
                      if (!actorFirst && (split || !code)) ...actorsSection,
                    ],
                    if (showPosts && forum) ...[
                      section(
                        SearchTab.posts,
                        threads.length > maxPosts ||
                            posts.error == null && posts.nextPage != null ||
                            posts.error != null &&
                                session.previousPosts != null,
                      ),
                      if (posts.error != null)
                        SliverToBoxAdapter(
                          child: _Retry(
                            error: posts.error!,
                            onRetry: posts.retry,
                          ),
                        ),
                      for (final item in threads.take(maxPosts))
                        SliverToBoxAdapter(child: PostTile(item: item)),
                    ],
                    if (!split && code) ...actorsSection,
                    if (showLibrary && (movies.loading || actors.loading) ||
                        showPosts && posts.loading)
                      const SliverToBoxAdapter(
                        child: Center(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: SizedBox.square(
                              dimension: 22,
                              child: ListProgress(strokeWidth: 2),
                            ),
                          ),
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  ],
                ),
              ),
            );
          }

          if (!split) return column(bounds.maxWidth);
          final left = LayoutBuilder(
            builder: (context, b) => column(b.maxWidth),
          );
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: narrow ? 970 : double.infinity,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (narrow)
                    SizedBox(
                      width: math.min(240 * scale, bounds.maxWidth * .45),
                      child: left,
                    )
                  else
                    Expanded(flex: 5, child: left),
                  VerticalDivider(width: 1, color: context.theme.colors.border),
                  Expanded(
                    flex: 3,
                    child: LayoutBuilder(
                      builder: (context, b) => column(b.maxWidth, right: true),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget section(SearchTab tab, bool more) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.only(left: 16, right: 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Text(
                tab.label,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (more)
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => select(tab),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(64, 48),
                    foregroundColor: context.theme.colors.mutedForeground,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '更多',
                        semanticsLabel: '更多${tab.label}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      const SizedBox(width: 2),
                      const Icon(FLucideIcons.chevronRight, size: 15),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _Retry extends StatelessWidget {
  const _Retry({required this.error, required this.onRetry});
  final Object error;
  final Future<void> Function() onRetry;
  @override
  Widget build(BuildContext context) {
    final reason = error;
    if (reason is ForumSearchLimit) {
      return _WaitToRetry(limit: reason, onRetry: onRetry);
    }
    return StatusView(
      message: reason is CatalogAccessFailure ? reason.message : '暂时无法加载',
      action: '重试',
      onAction: onRetry,
    );
  }
}

class _WaitToRetry extends StatefulWidget {
  const _WaitToRetry({required this.limit, required this.onRetry});
  final ForumSearchLimit limit;
  final Future<void> Function() onRetry;
  @override
  State<_WaitToRetry> createState() => _WaitToRetryState();
}

class _WaitToRetryState extends State<_WaitToRetry> {
  Timer? enable;
  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(_WaitToRetry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.limit != oldWidget.limit) schedule();
  }

  void schedule() {
    enable?.cancel();
    final wait = widget.limit.retryAt.difference(DateTime.now());
    enable = wait > Duration.zero
        ? Timer(wait, () => setState(() => enable = null))
        : null;
  }

  @override
  void dispose() {
    enable?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = enable == null;
    final until = widget.limit.retryAt;
    final clock = [
      until.hour,
      until.minute,
      until.second,
    ].map((v) => v.toString().padLeft(2, '0')).join(':');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: Row(
        children: [
          Expanded(child: Text(ready ? '论坛搜索已可重试' : '论坛搜索受限，$clock 后可重试')),
          TextButton(
            onPressed: ready ? widget.onRetry : null,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
