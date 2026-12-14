import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/discovery_filter.dart';
import 'package:jnext/features/javdb/javdb_models.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/profile/favorite_filters.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'support.dart';

class RankingSite extends SupplementSite {
  bool wrongZone = false;
  final topPages = <int>[];
  @override
  Map<String, dynamic> movie([String id = 'sample']) {
    final raw = super.movie(id);
    if (id.startsWith('normal') || id.startsWith('top')) {
      raw.addAll({
        'number':
            'DEMO-${id.replaceAll(RegExp(r'[^0-9]'), '').padLeft(3, '0')}',
        'type': 0,
        'title': '虚构普通影片 $id',
      });
    }
    return raw;
  }

  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (denied || offline || r.uri.path == '/api/v1/users') {
      return super.respond(r);
    }
    final path = r.uri.path;
    if (path == '/api/v1/rankings') {
      final fc2 = r.uri.queryParameters['type'] == '3' && !wrongZone;
      return jsonBody({
        'movies': [
          movie(fc2 ? 'sample' : 'normal1'),
          movie(fc2 ? 'other' : 'normal2'),
        ],
      });
    }
    if (path == '/api/v1/rankings/playback') {
      return jsonBody({
        'movies': [movie('normal1'), movie('sample')],
      });
    }
    if (path == '/api/v1/movies/tags' &&
        r.uri.queryParameters['filter_by']!.startsWith('0:')) {
      return jsonBody({
        'movies': [movie('normal1')],
        'current_page': 1,
      });
    }
    if (path == '/api/v1/movies/top') {
      final page = int.parse(r.uri.queryParameters['page']!);
      final limit = int.parse(r.uri.queryParameters['limit']!);
      topPages.add(page);
      return jsonBody({
        'movies': [
          for (var i = 0; i < limit; i++) movie('top${(page - 1) * 20 + i}'),
        ],
        'current_page': page,
      });
    }
    return super.respond(r);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('rankings preserve site order and finite lists never repeat the first batch', () async {
    final f = await supplement(fixture: RankingSite()), store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final query = FeedQuery(
      ContentKind.movie,
      filter: const DiscoveryFilter().key,
    );
    final result = await repo.fetch(query, 0);
    expect(result.items.map((m) => m.id), [
      'javdb:movie:normal1',
      'javdb:movie:normal2',
    ]);
    expect(result.nextPage, null);
    expect(
      (await repo.load(result.items.first.id))!.movieInfo!.fields['制作商'],
      '虚构制作商',
    );
    final detail = (await repo.load(result.items.first.id))!;
    expect(detail.movieInfo!.vendors['制作商']!.id, 'javdb:maker:maker:0');
    await repo.fetch(
      FeedQuery(
        ContentKind.movie,
        filter: detail.movieInfo!.vendors['制作商']!.id,
      ),
      0,
    );
    expect(
      f.site.adapter.calls.last.uri.queryParameters['filter_by'],
      startsWith('0:m:maker'),
    );
    final count = f.site.adapter.calls.length;
    expect((await repo.fetch(query, 1)).items, isEmpty);
    expect(f.site.adapter.calls.length, count);
    expect(
      f.site.adapter.calls
          .where((r) => r.uri.path == '/api/v1/rankings')
          .single
          .uri
          .queryParameters,
      containsPair('period', 'weekly'),
    );
  });
  test('FC2 ranking rejects ordinary response instead of mislabelling it; playback stays global', () async {
    final site = RankingSite(), f = await supplement(fixture: RankingSite());
    // A separate fixture makes the mismatched response explicit.
    final wrong = await supplement(fixture: site);
    site.wrongZone = true;
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      wrong.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final query = FeedQuery(
      ContentKind.movie,
      filter: const DiscoveryFilter(zone: JavdbZone.fc2).key,
    );
    await expectLater(repo.fetch(query, 0), throwsA(isA<CatalogFailure>()));
    final other = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(other.dispose);
    final global = await other.fetch(
      FeedQuery(
        ContentKind.movie,
        filter: const DiscoveryFilter(
          kind: DiscoveryKind.playback,
          zone: null,
          period: JavdbPeriod.monthly,
        ).key,
      ),
      0,
    );
    expect(global.items.map((m) => m.movieCode), ['DEMO-001', 'FC2-1234567']);
    expect(global.nextPage, null);
  });
  test('Top250 requests pages and rank offset, limits the final batch and stops at 250', () async {
    final f = await supplement(fixture: RankingSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final q = FeedQuery(
      ContentKind.movie,
      filter: const DiscoveryFilter(
        kind: DiscoveryKind.top250,
        zone: null,
        year: 2025,
      ).key,
    );
    final first = await repo.fetch(q, 0),
        next = await repo.fetch(q, 1),
        last = await repo.fetch(q, 12);
    expect(first.items.first.id, 'javdb:movie:top0');
    expect(next.items.first.id, 'javdb:movie:top20');
    expect(next.nextPage, 2);
    expect(last.items.length, 10);
    expect(last.nextPage, null);
    final fields = f.site.adapter.calls
        .where((r) => r.uri.path == '/api/v1/movies/top')
        .last
        .uri
        .queryParameters;
    expect(fields['type'], 'year');
    expect(fields['type_value'], '2025');
    expect(fields['start_rank'], '241');
    expect(fields['ignore_watched'], 'false');
    expect((await repo.fetch(q, 13)).items, isEmpty);
  });
  test('ranking combinations reject unsupported sections and conflicting year filters', () {
    for (final key in [
      'javdb:ranking:movies:1:weekly:',
      'javdb:ranking:playback:3:weekly:',
      'javdb:ranking:top250:3:weekly:2025',
    ]) {
      expect(() => DiscoveryFilter.parse(key), throwsA(anything));
    }
    expect(const DiscoveryFilter().conditions, isEmpty);
    expect(
      const DiscoveryFilter(
        kind: DiscoveryKind.playback,
        zone: null,
      ).conditions,
      ['播放排行'],
    );
  });
  test('favorite deduplication groups numbers without combining account record identities', () {
    CatalogItem film(String id, String code) => CatalogItem(
      id: id,
      kind: ContentKind.movie,
      title: '虚构影片',
      subtitle: '',
      body: '',
      movieCode: code,
    );
    final a = film('javbus:movie:A', 'DEMO-001'),
        b = film('javdb:movie:B', 'demo-001');
    final groups = groupFavoriteMovies([
      a,
      b,
      film('javdb:movie:C', 'FC2-PPV-123'),
      film('javdb:movie:D', 'FC2-123'),
    ]);
    expect(groups.length, 2);
    expect(groups['DEMO-001']!.map((m) => m.id), [a.id, b.id]);
    expect(groups['FC2-123']!.length, 2);
  });
}
