import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/discovery_filter.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/weekly_recommendations.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';

import 'discovery_test.dart';
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'support.dart';

class WeeklySite extends RankingSite {
  int latest = 51;
  bool wrongPeriod = false,
      wrongPage = false,
      malformed = false,
      failPeriods = false;
  int? detailType;
  Completer<ResponseBody>? weeklyResponse;
  List<String> ids = ['normal2', 'normal1', 'normal2'];
  @override
  Map<String, dynamic> movie([String id = 'sample']) {
    final raw = super.movie(id);
    if (detailType != null) raw['type'] = detailType;
    return raw;
  }

  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (denied || offline || r.uri.path == '/api/v1/users') {
      return super.respond(r);
    }
    if (r.uri.path == '/api/v1/movies/recommend') {
      final requested = int.parse(r.uri.queryParameters['period']!);
      return weeklyResponse?.future ??
          jsonBody({
            'period': wrongPeriod
                ? 999
                : requested == -1
                ? latest
                : requested,
            'movies': malformed
                ? 'invalid'
                : [
                    for (final id in ids)
                      {
                        ...movie(id)
                          ..remove('type')
                          ..remove('tags')
                          ..remove('has_cnsub'),
                      },
                  ],
          });
    }
    if (r.uri.path == '/api/v1/movies/recommend_periods') {
      if (failPeriods) {
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        );
      }
      final page = int.parse(r.uri.queryParameters['page']!);
      return jsonBody({
        'current_page': wrongPage ? 1 : page,
        'periods': [
          for (var i = (page - 1) * 3; i < page * 3 && i < 5; i++)
            {
              'period': latest - i,
              'created_at': '${DateTime.now().year}-12-${17 - i}T00:30:00Z',
              'movies_count': 2,
              'views_count': 0,
            },
        ],
      });
    }
    return super.respond(r);
  }
}

void main() {
  test(
    'same ten films reuse verified classifications and first period page',
    () async {
      final site = WeeklySite()..ids = List.generate(10, (i) => 'normal$i');
      final f = await supplement(fixture: site);
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      final calls = site.adapter.calls;
      var start = calls.length;
      expect((await repo.fetchRecommendations(-1)).items, hasLength(10));
      expect(calls.length - start, 12);
      start = calls.length;
      expect((await repo.fetchRecommendations(-1)).items, hasLength(10));
      expect(calls.length - start, 1);
      await repo.fetchRecommendationPeriods();
      expect(calls.length - start, 1);
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();
  test('weekly uses only the issue parameter, verifies unknown types and retains site order', () async {
    final f = await supplement(fixture: WeeklySite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final result = await repo.fetchRecommendations(-1);
    expect(result.period, 51);
    expect(result.issue!.id, 51);
    expect(result.items.map((m) => m.id), [
      'javdb:movie:normal2',
      'javdb:movie:normal1',
    ]);
    expect(
      result.items.every(
        (m) => m.movieSource == MovieSource.regular && m.resourceTags.isEmpty,
      ),
      true,
    );
    expect(result.items.every((m) => m.movieInfo == null), true);
    final calls = f.site.adapter.calls;
    expect(
      calls
          .where((c) => c.uri.path == '/api/v1/movies/recommend')
          .single
          .uri
          .queryParameters,
      containsPair('period', '-1'),
    );
    expect(
      calls.where((c) => c.uri.path.startsWith('/api/v4/movies/')),
      hasLength(2),
    );
    final count = calls.length;
    final empty = await repo.fetch(
      FeedQuery(
        ContentKind.movie,
        filter: const DiscoveryFilter.recommendations().key,
      ),
      1,
    );
    expect(empty.items, isEmpty);
    expect(empty.nextPage, null);
    expect(calls.length, count);
    expect((await repo.load(result.items.first.id))!.movieInfo, isNotNull);
  });

  test('known exact detail classifications avoid repeat lookups, preserving list order', () async {
    final site = WeeklySite();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    await repo.refreshDetail('javdb:movie:normal1');
    final before = site.adapter.calls.length;
    final page = await repo.fetchRecommendations(-1);
    expect(page.items.map((i) => i.id), [
      'javdb:movie:normal2',
      'javdb:movie:normal1',
    ]);
    expect(
      site.adapter.calls
          .skip(before)
          .where((r) => r.uri.path.startsWith('/api/v4/movies/'))
          .single
          .uri
          .path,
      '/api/v4/movies/normal2',
    );
  });
  test('period pages end independently from finite films and reject wrong responses', () async {
    final site = WeeklySite(), f = await supplement(fixture: WeeklySite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final first = await repo.fetchRecommendationPeriods();
    final next = await repo.fetchRecommendationPeriods(page: 2);
    expect(first.items.map((p) => p.id), [51, 50, 49]);
    expect(first.nextPage, 2);
    expect(next.items.map((p) => p.id), [48, 47]);
    expect(next.nextPage, null);
    final other = await supplement(fixture: site);
    final bad = SupplementCatalog(
      TestCatalogRepository(),
      other.session,
      MemoryStore(),
    );
    addTearDown(bad.dispose);
    site.wrongPage = true;
    await expectLater(
      bad.fetchRecommendationPeriods(page: 2),
      throwsA(isA<CatalogFailure>()),
    );
    site.wrongPeriod = true;
    await expectLater(
      bad.fetchRecommendations(50),
      throwsA(isA<CatalogFailure>()),
    );
    site.wrongPeriod = false;
    site.malformed = true;
    await expectLater(bad.fetchRecommendations(-1), throwsA(anything));
  });

  test('unavailable dates fall back to real issue IDs and out-of-scope types never leak', () async {
    final site = WeeklySite()..failPeriods = true;
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    expect((await repo.fetchRecommendations(-1)).label, '第 51 期');
    site.detailType = 4;
    expect((await repo.fetchRecommendations(-1)).items, isEmpty);
    site.detailType = 1;
    expect((await repo.fetchRecommendations(-1)).items, isEmpty);
    site.detailType = 9;
    await expectLater(
      repo.fetchRecommendations(-1),
      throwsA(isA<CatalogFailure>()),
    );
  });

  test('bounded disk cache separates issues/accounts; latest changes only on refresh', () async {
    final dir = await Directory.systemTemp.createTemp('jnext-weekly-cache-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = DiskCache(() async => dir), site = WeeklySite();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
      cache: cache,
    );
    addTearDown(repo.dispose);
    await repo.fetchRecommendations(-1);
    await repo.fetchRecommendations(50);
    site.latest = 52;
    site.offline = true;
    expect((await repo.cachedRecommendations(-1))!.period, 51);
    expect((await repo.cachedRecommendations(50))!.period, 50);
    expect(await repo.cachedRecommendations(49), null);
    site.offline = false;
    expect((await repo.fetchRecommendations(-1)).period, 52);
    final other = await supplement(fixture: WeeklySite()..user = '202');
    final separate = SupplementCatalog(
      TestCatalogRepository(),
      other.session,
      MemoryStore(),
      cache: cache,
    );
    addTearDown(separate.dispose);
    expect(await separate.cachedRecommendations(-1), null);
  });

  test(
    'late session reads cannot populate recommendations or summaries',
    () async {
      final site = WeeklySite(), f = await supplement(fixture: WeeklySite());
      final actual = await supplement(fixture: site);
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        actual.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      site.weeklyResponse = Completer<ResponseBody>();
      final pending = repo.fetchRecommendations(-1);
      final check = expectLater(pending, throwsA(isA<CatalogAccessFailure>()));
      await Future<void>.delayed(Duration.zero);
      await actual.session.logout();
      site.weeklyResponse!.complete(jsonBody({'period': 51, 'movies': []}));
      await check;
      expect(repo.find('javdb:movie:normal1'), null);
      expect(f.session.available, true);
    },
  );

  test('controller preserves loaded content on failure and ignores disposed results', () async {
    final old = WeeklyRecommendations(51, []);
    final pending = Completer<WeeklyRecommendations>();
    final controller = WeeklyRecommendationsController(
      cached: () async => old,
      fetch: () => pending.future,
    );
    final load = controller.restore();
    await Future<void>.delayed(Duration.zero);
    expect(controller.data, old);
    pending.completeError(const CatalogFailure('offline'));
    await load;
    expect(controller.data, old);
    expect(controller.error, isA<CatalogFailure>());
    controller.dispose();
    final late = Completer<WeeklyRecommendations>();
    final disposed = WeeklyRecommendationsController(
      cached: () async => null,
      fetch: () => late.future,
    );
    final result = disposed.refresh();
    disposed.dispose();
    late.complete(WeeklyRecommendations(52, []));
    await result;
    expect(disposed.data, null);
  });

  test('issue keys preserve old ranking preferences and reject invalid weekly combinations', () {
    for (final period in [-1, 51, 50]) {
      final filter = DiscoveryFilter.recommendations(period: period);
      expect(DiscoveryFilter.parse(filter.key).recommendationPeriod, period);
    }
    expect(
      DiscoveryFilter.parse(const DiscoveryFilter().key).kind,
      DiscoveryKind.movies,
    );
    for (final key in [
      'javdb:recommendations:0',
      'javdb:recommendations:-2',
      'javdb:recommendations:abc',
      'javdb:ranking:recommendations:0:weekly:',
    ]) {
      expect(() => DiscoveryFilter.parse(key), throwsA(anything));
    }
  });
}
