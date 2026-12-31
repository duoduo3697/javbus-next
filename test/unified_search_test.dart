import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'support.dart';

CatalogItem film(
  String id,
  String code, [
  MovieSource source = MovieSource.regular,
]) => CatalogItem(
  id: id,
  kind: ContentKind.movie,
  title: 'Fictional film',
  subtitle: '',
  body: '',
  movieCode: code,
  movieSource: source,
);

class SearchLanes extends TestCatalogRepository {
  SearchLanes(this.read);
  final Future<ContentPage> Function(FeedQuery, int, Uri?) read;
  final calls = <(FeedQuery, int, Uri?)>[];
  @override
  Future<ContentPage> fetch(FeedQuery q, int page, {Uri? pageUrl}) {
    calls.add((q, page, pageUrl));
    return read(q, page, pageUrl);
  }
}

void main() {
  test(
    'a late Bus alias updates navigation without replacing displayed cards',
    () async {
      final bus = Completer<ContentPage>();
      final alias = film('javdb:movie:a', 'DEMO-001');
      final preferred = film('javbus:movie:a', 'DEMO-001');
      final repo = SearchLanes((q, p, u) async {
        if (q.filter == null) return bus.future;
        return ContentPage([alias], null);
      });
      final search = MovieSearchController(
        repo,
        'DEMO-001',
        MovieSearchType.censored,
        MovieRange.all,
      );
      addTearDown(search.dispose);
      final loading = search.start();
      await Future<void>.delayed(Duration.zero);
      final items = search.items;
      expect(items.single, same(alias));
      bus.complete(ContentPage([preferred], null));
      await loading;
      await Future<void>.delayed(Duration.zero);
      expect(search.items, same(items));
      expect(search.preferred(alias), same(preferred));
      expect(search.recordsFor(alias), [preferred, alias]);
    },
  );

  test(
    'loading and pagination errors reuse rows until a new exact match arrives',
    () async {
      final pending = Completer<ContentPage>();
      var retry = false;
      final repo = SearchLanes((q, p, u) async {
        if (p == 0) {
          return ContentPage([film('javbus:movie:a', 'OTHER-001')], 1);
        }
        if (!retry) return pending.future;
        return ContentPage([film('javbus:movie:b', 'DEMO-001')], null);
      });
      final search = MovieSearchController(
        repo,
        'DEMO-001',
        MovieSearchType.censored,
        MovieRange.all,
        includeSupplement: false,
      );
      addTearDown(search.dispose);
      await search.start();
      await Future<void>.delayed(Duration.zero);
      final matches = search.matches, items = search.items;
      expect(items.single.movieCode, 'OTHER-001');
      final next = search.loadMore();
      await Future<void>.delayed(Duration.zero);
      expect(search.loading, isTrue);
      expect(search.matches, same(matches));
      expect(search.items, same(items));
      pending.completeError(const CatalogNetworkFailure('Fictional failure'));
      await next;
      await Future<void>.delayed(Duration.zero);
      expect(search.failedPagination, isTrue);
      expect(search.matches, same(matches));
      expect(search.items, same(items));
      retry = true;
      await search.retryPagination();
      await Future<void>.delayed(Duration.zero);
      expect(search.items.map((item) => item.movieCode), [
        'DEMO-001',
        'OTHER-001',
      ]);
      expect(search.items.last, same(items.single));
    },
  );

  test('concurrent first pages show early results; deduplicate by category and prefer Bus detail', () async {
    final bus = Completer<ContentPage>();
    final repo = SearchLanes((q, p, u) async {
      if (q.filter == null) return bus.future;
      if (q.filter!.endsWith(':0')) {
        return ContentPage([film('javdb:movie:a', 'demo-001')], null);
      }
      if (q.filter!.endsWith(':3')) {
        return ContentPage([
          film('javdb:movie:b', 'FC2-PPV-123', MovieSource.fc2),
        ], null);
      }
      return ContentPage([
        film('javdb:movie:c', 'DEMO-001', MovieSource.anime),
      ], null);
    });
    final search = MovieSearchController(
      repo,
      'DEMO-001',
      MovieSearchType.all,
      MovieRange.magnet,
    );
    addTearDown(search.dispose);
    final loading = search.start();
    await Future<void>.delayed(Duration.zero);
    expect(repo.calls.length, 3);
    expect(repo.calls.every((c) => c.$1.movieRange == MovieRange.magnet), true);
    expect(search.loading, true);
    expect(search.matches.length, 2);
    final initial = search.matches.map((m) => m.display.id).toList();
    bus.complete(
      ContentPage([
        film('javbus:movie:a', 'DEMO-001'),
        film('javbus:movie:d', 'DEMO-002'),
      ], null),
    );
    await loading;
    await Future<void>.delayed(Duration.zero);
    expect(search.matches.length, 3);
    expect(search.matches.take(2).map((m) => m.display.id), initial);
    final match = search.matches.first;
    expect(match.records.map((i) => i.id), ['javbus:movie:a', 'javdb:movie:a']);
    expect(search.preferred(match.display).id, 'javbus:movie:a');
    expect(
      search.matches
          .where((m) => m.display.resolvedMovieSource == MovieSource.anime)
          .length,
      0,
    );
  });

  test('independent URLs and cursors continue through duplicate-only pages and ended lanes', () async {
    final uri = Uri.parse('https://www.javbus.com/search/fiction/page/5');
    final repo = SearchLanes((q, p, u) async {
      if (q.filter == null) {
        return p == 0
            ? ContentPage([film('javbus:movie:a', 'DEMO-001')], 5, nextUrl: uri)
            : ContentPage([film('javbus:movie:c', 'DEMO-003')], null);
      }
      if (q.filter!.endsWith(':0')) {
        return p < 2
            ? ContentPage([film('javdb:movie:a', 'DEMO-001')], p + 1)
            : ContentPage([film('javdb:movie:b', 'DEMO-002')], null);
      }
      return const ContentPage([], null);
    });
    final search = MovieSearchController(
      repo,
      'fiction',
      MovieSearchType.all,
      MovieRange.all,
    );
    addTearDown(search.dispose);
    await search.start();
    await Future<void>.delayed(Duration.zero);
    await search.loadMore();
    await Future<void>.delayed(Duration.zero);
    expect(repo.calls.where((c) => c.$1.filter == null).last.$2, 5);
    expect(repo.calls.where((c) => c.$1.filter == null).last.$3, uri);
    expect(search.matches.length, 2);
    expect(search.hasMore, true);
    await search.loadMore();
    await Future<void>.delayed(Duration.zero);
    expect(search.matches.length, 3);
    expect(search.hasMore, false);
    expect(repo.calls.where((c) => c.$1.filter == 'javdb:search:3').length, 1);
    expect(repo.calls.where((c) => c.$1.filter == 'javdb:search:4').length, 0);
    final calls = repo.calls.length;
    await search.loadMore();
    expect(repo.calls.length, calls);
  });

  test(
    'partial failure retries only failed lane; other lane can keep paginating',
    () async {
      var fail = true;
      final repo = SearchLanes((q, p, u) async {
        if (q.filter != null) {
          if (fail) throw const CatalogNetworkFailure('Fictional failure');
          return ContentPage([film('javdb:movie:b', 'DEMO-002')], null);
        }
        return ContentPage([
          film('javbus:movie:$p', 'DEMO-00${p + 1}'),
        ], p == 0 ? 1 : null);
      });
      final search = MovieSearchController(
        repo,
        'fiction',
        MovieSearchType.censored,
        MovieRange.all,
      );
      addTearDown(search.dispose);
      await search.start();
      await Future<void>.delayed(Duration.zero);
      expect(search.hasErrors, true);
      expect(search.matches.length, 1);
      await search.loadMore();
      expect(repo.calls.where((c) => c.$1.filter != null).length, 1);
      fail = false;
      await search.retry();
      await Future<void>.delayed(Duration.zero);
      expect(search.hasErrors, false);
      expect(search.matches.length, 2);
      expect(repo.calls.where((c) => c.$1.filter == null).length, 2);
    },
  );

  test('refresh drops removed matches and old aliases; failed refresh retains readable data', () async {
    var generation = 0;
    final repo = SearchLanes((q, p, u) async {
      if (generation == 2) {
        throw const CatalogNetworkFailure('Fictional failure');
      }
      return ContentPage([
        film(
          q.filter == null
              ? 'javbus:movie:$generation'
              : 'javdb:movie:$generation',
          'DEMO-$generation',
        ),
      ], null);
    });
    final search = MovieSearchController(
      repo,
      'fiction',
      MovieSearchType.censored,
      MovieRange.all,
    );
    addTearDown(search.dispose);
    await search.start();
    await Future<void>.delayed(Duration.zero);
    generation = 1;
    await search.refresh();
    expect(search.matches.single.display.movieCode, 'DEMO-1');
    expect(search.matches.single.records.length, 2);
    generation = 2;
    await search.refresh();
    expect(search.matches.single.display.movieCode, 'DEMO-1');
    expect(search.hasErrors, true);
  });

  test('disposing during delayed search never publishes stale data into next search', () async {
    final pending = Completer<ContentPage>();
    final old = MovieSearchController(
      SearchLanes((q, p, u) => pending.future),
      'old',
      MovieSearchType.fc2,
      MovieRange.all,
    );
    final future = old.start();
    old.dispose();
    final fresh = MovieSearchController(
      SearchLanes(
        (q, p, u) async => ContentPage([
          film('javdb:movie:new', 'FC2-123', MovieSource.fc2),
        ], null),
      ),
      'new',
      MovieSearchType.fc2,
      MovieRange.all,
    );
    addTearDown(fresh.dispose);
    await fresh.start();
    pending.complete(const ContentPage([], null));
    await future;
    await Future<void>.delayed(Duration.zero);
    expect(fresh.matches.single.display.id, 'javdb:movie:new');
  });
}
