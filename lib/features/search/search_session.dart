import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/state/feed_controller.dart';
import 'movie_search_controller.dart';

enum SearchTab {
  overview('综合'),
  movies('影片'),
  actors('演员'),
  posts('帖子');

  const SearchTab(this.label);
  final String label;
}

typedef SearchFilter = ({MovieSearchType type, MovieRange range});

/// One submission owns the first pages and their cursors, independently of
/// which widgets are mounted. A movie link only opens the movie lane initially.
class SearchSession {
  SearchSession(
    this.repository,
    this.keyword,
    SearchFilter filter, {
    required bool merged,
    required SearchTab initial,
    this.previousPosts,
  }) {
    replaceMovies(filter, merged: merged);
    activate(initial);
  }

  final CatalogRepository repository;
  final String keyword;
  final ({String keyword, List<CatalogItem> items})? previousPosts;
  MovieSearchController? _movies;
  MovieSearchController get movies => _movies!;
  FeedController? _actors, _posts;
  FeedController get actors => _actors!;
  FeedController get posts => _posts!;
  bool get loading =>
      movies.loading ||
      (_actors?.loading ?? false) ||
      (_posts?.loading ?? false);

  void activate(SearchTab tab) {
    if (tab == SearchTab.overview || tab == SearchTab.actors) {
      _actors ??= (FeedController(
        repository,
        FeedQuery(ContentKind.actress, keyword: keyword),
      )..restore());
    }
    if (tab == SearchTab.overview || tab == SearchTab.posts) {
      _posts ??= (FeedController(
        repository,
        FeedQuery(
          ContentKind.post,
          keyword: keyword,
          order: ForumOrder.updated,
        ),
      )..restore());
    }
  }

  void replaceMovies(SearchFilter value, {required bool merged}) {
    _movies?.dispose();
    _movies = MovieSearchController(
      repository,
      keyword,
      value.type,
      value.range,
      includeSupplement: merged,
    )..start();
  }

  ({String keyword, List<CatalogItem> items})? get lastPosts {
    final hits = _posts?.items;
    if (_posts?.error is CatalogAccessFailure) return null;
    if (hits == null || hits.isEmpty) return previousPosts;
    return (keyword: keyword, items: List.unmodifiable(hits.take(5)));
  }

  Listenable get updates => Listenable.merge([movies, actors, posts]);

  Future<void> refresh({required bool library, required bool forum}) async {
    final failed =
        library && (movies.hasErrors || actors.error != null) ||
        forum && posts.error != null;
    await Future.wait([
      if (library && !movies.loading && (!failed || movies.hasErrors))
        movies.pullRefresh(),
      if (library && !actors.loading && (!failed || actors.error != null))
        actors.error == null ? actors.refresh() : actors.retry(),
      if (forum && !posts.loading && (!failed || posts.error != null))
        posts.error == null ? posts.refresh() : posts.retry(),
    ]);
  }

  void dispose() {
    movies.dispose();
    _actors?.dispose();
    _posts?.dispose();
  }
}
