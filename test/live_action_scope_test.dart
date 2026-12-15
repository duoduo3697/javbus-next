import 'dart:io';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';

import 'browse_test.dart';
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'support.dart';

class MixedRankingSite extends BrowseSite {
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (r.uri.path.contains('rankings') || r.uri.path == '/api/v1/movies/top') {
      return jsonBody({
        'movies': [movie('anime1')],
        'current_page': 1,
        'has_more': true,
      });
    }
    return super.respond(r);
  }
}

void main() {
  test('all searches and local matching use only live-action lanes', () {
    final queries = movieSearchQueries(
      'fiction',
      MovieSearchType.all,
      MovieRange.all,
    );
    expect(queries.map((q) => q.filter), [
      null,
      'javdb:search:0',
      'javdb:search:3',
    ]);
    expect(movieSearchLabels.values, ['全部', '有码', 'FC2']);
  });

  test(
    'removed queries and entity contexts never issue network requests',
    () async {
      final f = await supplement(fixture: BrowseSite());
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      final before = f.site.adapter.calls.length;
      for (final query in [
        const FeedQuery(ContentKind.movie, movieSource: MovieSource.anime),
        const FeedQuery(
          ContentKind.movie,
          keyword: 'fiction',
          filter: 'javdb:search:4',
        ),
        FeedQuery(ContentKind.movie, filter: const BrowseFilter(zone: 4).key),
        for (final type in ['genre', 'actress', 'maker', 'series', 'director'])
          FeedQuery(ContentKind.movie, filter: 'javdb:$type:old:4'),
      ]) {
        await expectLater(repo.fetch(query, 0), throwsA(isA<CatalogFailure>()));
        await expectLater(
          repo.cachedFeed(query, 0),
          throwsA(isA<CatalogFailure>()),
        );
      }
      await expectLater(
        repo.load('javdb:actress:old:4'),
        throwsA(isA<CatalogFailure>()),
      );
      expect(f.site.adapter.calls.length, before);
    },
  );

  test('legacy favorites and snapshots stay classified, while details and writes are blocked', () async {
    final f = await supplement(fixture: BrowseSite());
    final store = MemoryStore();
    final item = SupplementCatalog.movie(
      f.site.movie('anime1'),
      fc2Only: false,
    );
    await store.setFavorite(
      item.id,
      true,
      owner: f.session.owner!,
      summary: item,
    );
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final before = f.site.adapter.calls.length;
    expect((await repo.summary(item.id))!.movieSource, MovieSource.anime);
    await expectLater(repo.load(item.id), throwsA(isA<CatalogFailure>()));
    await expectLater(
      repo.refreshDetail(item.id),
      throwsA(isA<CatalogFailure>()),
    );
    await expectLater(
      repo.setWanted(item, false),
      throwsA(isA<CatalogFailure>()),
    );
    await expectLater(
      repo.fetchResources(item),
      throwsA(isA<CatalogFailure>()),
    );
    expect(f.site.adapter.calls.length, before);
    expect(await store.favorites(owner: f.session.owner!), contains(item.id));
    expect(
      CacheSnapshots.decodeItem(CacheSnapshots.item(item)).movieSource,
      MovieSource.anime,
    );
  });

  test('unknown old detail IDs are checked from the actual response', () async {
    final f = await supplement(fixture: BrowseSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    await expectLater(
      repo.load('javdb:movie:anime1'),
      throwsA(isA<CatalogFailure>()),
    );
    expect(repo.find('javdb:movie:anime1'), isNull);
    expect(
      f.site.adapter.calls.any((r) => r.uri.path.endsWith('/anime1')),
      isTrue,
    );
    final regular = await repo.load('javdb:movie:normal1');
    expect(regular!.resolvedMovieSource, MovieSource.regular);
  });

  test('old cached lists hide known anime without losing the real next cursor or cache', () async {
    final f = await supplement(fixture: BrowseSite());
    final directory = await Directory.systemTemp.createTemp('jnext-scope-');
    addTearDown(() => directory.delete(recursive: true));
    final cache = DiskCache(() async => directory);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
      cache: cache,
    );
    addTearDown(repo.dispose);
    const query = FeedQuery(
      ContentKind.movie,
      filter: 'javdb:ranking:top250:all:weekly:',
    );
    final anime = SupplementCatalog.movie(
      f.site.movie('anime1'),
      fc2Only: false,
    );
    final key = feedCacheKey(f.session.owner!, query, 0, null);
    await cache.writeJson(key, CacheSnapshots.page(ContentPage([anime], 1)));
    final page = (await repo.cachedFeed(query, 0))!;
    expect(page.items, isEmpty);
    expect(page.nextPage, 1);
    final before = f.site.adapter.calls.length;
    await cache.writeJson(
      'v1/supplement/${f.session.owner!}/detail/${anime.id}',
      CacheSnapshots.item(anime),
    );
    await expectLater(repo.load(anime.id), throwsA(isA<CatalogFailure>()));
    expect(f.site.adapter.calls.length, before);
    final legacy = CacheSnapshots.item(anime)..remove('movieSource');
    await cache.writeJson(
      'v1/supplement/${f.session.owner!}/detail/${anime.id}',
      legacy,
    );
    await expectLater(repo.load(anime.id), throwsA(isA<CatalogFailure>()));
    expect(f.site.adapter.calls.length, greaterThan(before));
    expect(await cache.decode(key, CacheSnapshots.decodePage), isNotNull);
  });

  test(
    'mixed Top250 pages keep paging when all visible rows are removed',
    () async {
      final f = await supplement(fixture: MixedRankingSite());
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      final page = await repo.fetch(
        const FeedQuery(
          ContentKind.movie,
          filter: 'javdb:ranking:top250:all:weekly:',
        ),
        0,
      );
      expect(page.items, isEmpty);
      expect(page.nextPage, 1);
    },
  );

  test('live-action details exclude explicit anime recommendations', () {
    final site = BrowseSite();
    final raw = {
      ...site.movie('normal1'),
      'relative_movies': [site.movie('anime1'), site.movie('normal2')],
    };
    final item = SupplementCatalog.movie(raw, fc2Only: false, detail: true);
    expect(item.movieInfo!.relatedMovies!.map((i) => i.id), [
      'javdb:movie:normal2',
    ]);
  });
}
