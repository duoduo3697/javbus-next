import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/movie_identity.dart';
import '../../shared/state/feed_controller.dart';

enum MovieSearchType { all, censored, fc2 }

const movieSearchLabels = {
  MovieSearchType.all: '全部',
  MovieSearchType.censored: '有码',
  MovieSearchType.fc2: 'FC2',
};

class MovieSearchMatch {
  MovieSearchMatch(this.display, this.records);
  final CatalogItem display;
  final List<CatalogItem> records;
  CatalogItem get preferred =>
      records.where((i) => i.isRemoteMovie).firstOrNull ?? records.first;
}

List<FeedQuery> movieSearchQueries(
  String keyword,
  MovieSearchType type,
  MovieRange range, {
  bool includeBus = true,
  bool includeSupplement = true,
}) => [
  if (includeBus &&
      (type == MovieSearchType.all || type == MovieSearchType.censored))
    FeedQuery(ContentKind.movie, keyword: keyword, movieRange: range),
  if (includeSupplement)
    for (final zone in switch (type) {
      MovieSearchType.all => [0, 3],
      MovieSearchType.censored => [0],
      MovieSearchType.fc2 => [3],
    })
      FeedQuery(
        ContentKind.movie,
        keyword: keyword,
        movieRange: range,
        filter: 'javdb:search:$zone',
        movieSource: zone == 3 ? MovieSource.fc2 : MovieSource.regular,
      ),
];

String movieSearchIdentity(CatalogItem item, {String? code}) {
  final number = normalizeMovieCode(code ?? item.movieCode ?? '');
  return number.isEmpty ? item.id : '${item.resolvedMovieSource.name}:$number';
}

/// Each lane retains its own cursor, snapshots, failure and retry via FeedController.
class MovieSearchController extends ChangeNotifier {
  MovieSearchController(
    CatalogRepository repository,
    this.keyword,
    MovieSearchType type,
    MovieRange range, {
    bool includeBus = true,
    bool includeSupplement = true,
  }) {
    final queries = movieSearchQueries(
      keyword,
      type,
      range,
      includeBus: includeBus,
      includeSupplement: includeSupplement,
    );
    feeds = [
      for (final query in queries)
        FeedController(repository, query)..addListener(_changed),
    ];
  }
  final String keyword;
  late final List<FeedController> feeds;
  final _matches = <String, MovieSearchMatch>{};
  List<List<CatalogItem>> _mergedFeeds = const [];
  List<MovieSearchMatch> _ordered = const [];
  List<CatalogItem> _items = const [];
  List<MovieSearchMatch> get matches => _ordered;
  List<CatalogItem> get items => _items;
  bool _disposed = false, _scheduled = false, _refreshing = false;
  bool get loading => feeds.any((f) => f.loading);
  bool get hasErrors => feeds.any((f) => f.error != null);
  bool get hasMore => feeds.any((f) => f.nextPage != null && f.error == null);
  Object? get failure =>
      feeds.where((feed) => feed.error != null).firstOrNull?.error;
  String get failureRevision => feeds
      .map((feed) => feed.error == null ? '-' : '${feed.failureRevision}')
      .join(',');
  bool get failedPagination => feeds.any((feed) => feed.failedPagination);
  Future<void> retryPagination() => Future.wait(
    feeds
        .where((feed) => feed.failedPagination && !feed.loading)
        .map((feed) => feed.retry()),
  );
  Future<void> pullRefresh() => hasErrors ? retry() : refresh();
  String _key(CatalogItem item) => movieSearchIdentity(item);

  CatalogItem preferred(CatalogItem item) =>
      _matches[_key(item)]?.preferred ?? item;
  List<CatalogItem> recordsFor(CatalogItem item) =>
      _matches[_key(item)]?.records ?? [item];
  void _changed() {
    if (_disposed || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_disposed) return;
      if (!_refreshing) _merge();
      notifyListeners();
    });
  }

  void _merge({bool reset = false}) {
    // FeedController replaces its list for a snapshot, page or access denial.
    // Loading/error notifications alone leave both the rows and aliases intact.
    final sources = [for (final feed in feeds) feed.items];
    if (!reset && listEquals(_mergedFeeds, sources)) return;
    _mergedFeeds = sources;
    if (reset) _matches.clear();
    final incoming = <String, List<CatalogItem>>{};
    // Interleave available source ranks; late batches append without reshuffling.
    var index = 0;
    while (feeds.any((f) => index < f.items.length)) {
      for (final feed in feeds) {
        if (index >= feed.items.length) continue;
        final item = feed.items[index];
        if (isRemovedOnlineContent(item)) continue;
        final key = _key(item);
        final rows = incoming.putIfAbsent(key, () => []);
        if (!rows.any((row) => row.id == item.id)) rows.add(item);
      }
      index++;
    }
    _matches.removeWhere((key, _) => !incoming.containsKey(key));
    for (final entry in incoming.entries) {
      final previous = _matches[entry.key]?.display;
      _matches[entry.key] = MovieSearchMatch(
        // Keep the first source and row position, but use its latest snapshot.
        entry.value.firstWhere(
          (item) => item.id == previous?.id,
          orElse: () => entry.value.first,
        ),
        entry.value,
      );
    }
    final exact = normalizeMovieCode(keyword);
    final first = <MovieSearchMatch>[], rest = <MovieSearchMatch>[];
    for (final match in _matches.values) {
      final code = normalizeMovieCode(match.display.movieCode ?? '');
      (code == exact ? first : rest).add(match);
    }
    _ordered = List.unmodifiable(first..addAll(rest));
    final displayed = [for (final match in _ordered) match.display];
    if (!listEquals(displayed, _items)) _items = List.unmodifiable(displayed);
  }

  Future<void> start() => Future.wait(feeds.map((f) => f.restore()));
  Future<void> loadMore() => Future.wait(
    feeds
        .where((f) => f.error == null && !f.loading && f.nextPage != null)
        .map((f) => f.loadMore()),
  );
  Future<void> retry() => Future.wait(
    feeds.where((f) => f.error != null && !f.loading).map((f) => f.retry()),
  );
  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      await Future.wait(feeds.map((f) => f.refresh()));
    } finally {
      if (!_disposed) {
        _refreshing = false;
        _merge(reset: true);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final feed in feeds) {
      feed.removeListener(_changed);
      feed.dispose();
    }
    super.dispose();
  }
}
