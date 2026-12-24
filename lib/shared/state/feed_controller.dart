import 'package:flutter/foundation.dart';

import '../data/catalog.dart';
import '../data/cache_snapshots.dart';

/// Refresh invalidates in-flight pagination; failures preserve readable data.
class FeedController extends ChangeNotifier {
  FeedController(
    this.repository,
    this.query, {
    ContentPage? initialPage,
    Object? initialError,
    this.onFirstPage,
  }) {
    if (initialPage != null) {
      items = List.of(initialPage.items);
      nextPage = initialPage.nextPage;
      _nextUrl = initialPage.nextUrl;
    }
    error = initialError;
  }
  final ValueChanged<List<CatalogItem>>? onFirstPage;
  final CatalogRepository repository;
  final FeedQuery query;
  List<CatalogItem> items = [];
  int? nextPage = 0;
  Uri? _nextUrl;
  bool loading = false;
  Object? error;
  int _generation = 0;
  bool _disposed = false;
  int _failedPage = 0;
  Uri? _failedUrl;
  bool _failedRefresh = true;
  List<CatalogItem>? _failedBase;
  int get failureRevision => _generation;
  bool get failedPagination => error != null && !_failedRefresh;
  Future<void> retry() async {
    if (loading) return;
    await _load(
      _failedPage,
      refresh: _failedRefresh,
      pageUrl: _failedUrl,
      baseItems: _failedBase,
    );
  }

  Future<void> refresh() => _load(0, refresh: true);
  Future<void> refreshWith(Future<ContentPage?> Function(MovieRange) first) =>
      _load(0, refresh: true, first: first);
  Future<void> restore() => _load(0, refresh: true, preview: true);
  Future<void> loadMore() async {
    if (loading || nextPage == null || error != null) return;
    await _load(nextPage!, pageUrl: _nextUrl, preview: true);
  }

  Future<void> _load(
    int page, {
    bool refresh = false,
    Uri? pageUrl,
    bool preview = false,
    Future<ContentPage?> Function(MovieRange)? first,
    List<CatalogItem>? baseItems,
  }) async {
    if (_disposed || (loading && !refresh)) return;
    final generation = ++_generation;
    final previousItems = List<CatalogItem>.of(baseItems ?? items);
    loading = true;
    error = null;
    notifyListeners();
    try {
      if (preview && repository is CatalogSnapshots) {
        final saved = await (repository as CatalogSnapshots).cachedFeed(
          query,
          page,
          pageUrl: pageUrl,
        );
        if (_disposed || generation != _generation) return;
        if (saved != null) {
          items = <String, CatalogItem>{
            if (!refresh)
              for (final item in items) item.id: item,
            for (final item in saved.items) item.id: item,
          }.values.toList();
          nextPage = saved.nextPage;
          _nextUrl = saved.nextUrl;
          notifyListeners();
        }
      }
      final embedded = first == null ? null : await first(query.movieRange);
      if (_disposed || generation != _generation) return;
      final result =
          embedded ?? await repository.fetch(query, page, pageUrl: pageUrl);
      if (_disposed || generation != _generation) return;
      items = <String, CatalogItem>{
        if (!refresh)
          for (final item in previousItems) item.id: item,
        for (final item in result.items) item.id: item,
      }.values.toList();
      nextPage = result.nextPage;
      _nextUrl = result.nextUrl;
      if (page == 0) onFirstPage?.call(result.items);
    } catch (exception) {
      if (_disposed || generation != _generation) return;
      if (exception is CatalogAccessFailure) {
        items = [];
        nextPage = null;
      }
      error = exception;
      _failedPage = page;
      _failedUrl = pageUrl;
      _failedRefresh = refresh;
      _failedBase = previousItems;
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
