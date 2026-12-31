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

  // Only confirmed rows belong to the next page's base. A preview may
  // temporarily replace or add rows, including while a retry is pending.
  Map<String, CatalogItem>? _confirmed;

  void _publish(ContentPage page, {required bool preview}) {
    final base = _confirmed;
    final rows = preview && base != null
        ? Map.of(base)
        : base ?? <String, CatalogItem>{};
    for (final item in page.items) {
      rows[item.id] = item;
    }
    // Consumers compare list identities. Never mutate a published snapshot.
    items = rows.values.toList(growable: false);
    nextPage = page.nextPage;
    _nextUrl = page.nextUrl;
    if (!preview) _confirmed = nextPage == null ? null : rows;
  }

  int get failureRevision => _generation;
  bool get failedPagination => error != null && !_failedRefresh;
  Future<void> retry() async {
    if (loading) return;
    await _load(_failedPage, refresh: _failedRefresh, pageUrl: _failedUrl);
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
  }) async {
    if (_disposed || (loading && !refresh)) return;
    final generation = ++_generation;
    if (refresh) {
      _confirmed = null;
    } else {
      // An embedded initial page has no index until the user paginates.
      _confirmed ??= {for (final item in items) item.id: item};
    }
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
          _publish(saved, preview: true);
          notifyListeners();
        }
      }
      final embedded = first == null ? null : await first(query.movieRange);
      if (_disposed || generation != _generation) return;
      final result =
          embedded ?? await repository.fetch(query, page, pageUrl: pageUrl);
      if (_disposed || generation != _generation) return;
      _publish(result, preview: false);
      if (page == 0) onFirstPage?.call(result.items);
    } catch (exception) {
      if (_disposed || generation != _generation) return;
      if (exception is CatalogAccessFailure) {
        _confirmed = null;
        items = [];
        nextPage = null;
        _nextUrl = null;
      }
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
    _confirmed = null;
    items = [];
    super.dispose();
  }
}
