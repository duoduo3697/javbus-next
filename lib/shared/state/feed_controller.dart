import 'package:flutter/foundation.dart';

import '../data/catalog.dart';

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
  Future<void> retry() =>
      _load(_failedPage, refresh: _failedRefresh, pageUrl: _failedUrl);
  Future<void> refresh() => _load(0, refresh: true);
  Future<void> loadMore() async {
    if (loading || nextPage == null) return;
    await _load(nextPage!, pageUrl: _nextUrl);
  }

  Future<void> _load(int page, {bool refresh = false, Uri? pageUrl}) async {
    if (_disposed) return;
    final generation = ++_generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final result = await repository.fetch(query, page, pageUrl: pageUrl);
      if (_disposed || generation != _generation) return;
      items = <String, CatalogItem>{
        if (!refresh)
          for (final item in items) item.id: item,
        for (final item in result.items) item.id: item,
      }.values.toList();
      nextPage = result.nextPage;
      _nextUrl = result.nextUrl;
      if (page == 0) onFirstPage?.call(result.items);
    } catch (exception) {
      if (_disposed || generation != _generation) return;
      error = exception;
      _failedPage = page;
      _failedUrl = pageUrl;
      _failedRefresh = refresh;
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
