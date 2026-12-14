import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/browse_page.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'discovery_test.dart';
import 'supplement_test.dart';
import 'javdb_test.dart' show jsonBody;
import 'support.dart';

class BrowseSite extends RankingSite {
  bool wrongBrowseZone = false;
  @override
  Map<String, dynamic> movie([String id = 'sample']) {
    final value = super.movie(id);
    if (id.startsWith('anime')) {
      value.addAll({
        'number': 'ANIME-${id.endsWith('2') ? '002' : '001'}',
        'type': 4,
        'title': '虚构动漫',
        'relative_movies': [
          {'id': 'anime2', 'number': 'ANIME-002', 'type': 4},
        ],
      });
    }
    return value;
  }

  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    final path = r.uri.path;
    if (!denied &&
        !offline &&
        (path == '/api/v1/movies/tags' || path == '/api/v2/search')) {
      if (delayed != null) return delayed!.future;
      final page = int.parse(r.uri.queryParameters['page']!);
      final filter = r.uri.queryParameters['filter_by']?.split(':');
      final anime =
          filter?.first == '4' || r.uri.queryParameters['movie_type'] == '4';
      final row = movie(
        anime && !wrongBrowseZone
            ? (page == 1 ? 'anime1' : 'anime2')
            : (page == 1 ? 'sample' : 'other'),
      );
      row['has_cnsub'] = true;
      row['has_preview_images'] = true;
      row['magnets_count'] = 2;
      row['release_date'] =
          '${filter != null && filter.length > 4 && filter[4].isNotEmpty ? filter[4] : '2026'}-${filter != null && filter.length > 6 && filter[6].isNotEmpty ? filter[6].padLeft(2, '0') : '12'}-01';
      return jsonBody({
        'movies': page <= 2 ? [row] : [],
        'current_page': page,
      });
    }
    return super.respond(r);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('browse transports every allowed condition in seven slots and preserves them on page two', () async {
    final f = await supplement(fixture: BrowseSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    for (final zone in [3, 4]) {
      final filter = BrowseFilter(
        zone: zone,
        flags: ['m', 'c', 's', 'i'],
        tags: {'42': '虚构标签', '43': '虚构标签二'},
        year: 2025,
        month: 1,
        sort: BrowseSort.oldest,
      );
      final q = FeedQuery(ContentKind.movie, filter: filter.key);
      final first = await repo.fetch(q, 0), second = await repo.fetch(q, 1);
      expect(
        first.items.single.movieCode,
        zone == 3 ? 'FC2-1234567' : 'ANIME-001',
      );
      expect(
        second.items.single.movieCode,
        zone == 3 ? 'FC2-7654321' : 'ANIME-002',
      );
      expect(second.nextPage, 2);
      expect((await repo.fetch(q, 2)).nextPage, isNull);
      final calls = f.site.adapter.calls
          .where((r) => r.uri.path == '/api/v1/movies/tags')
          .toList();
      for (final r in calls.skip(calls.length - 3)) {
        expect(
          r.uri.queryParameters['filter_by'],
          '$zone:t:c,i,m,s:42,43:2025::1',
        );
        expect(r.uri.queryParameters['sort_by'], 'release');
        expect(r.uri.queryParameters['order_by'], 'asc');
      }
      final detail = await repo.load(first.items.single.id);
      expect(
        detail!.movieInfo!.genres.single.id,
        zone == 3 ? 'javdb:genre:tag' : 'javdb:genre:tag:4',
      );
    }
  });
  test('months can be selected independently and forbidden options cannot enter a saved query', () async {
    final f = await supplement(fixture: BrowseSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    await repo.fetch(
      FeedQuery(
        ContentKind.movie,
        filter: const BrowseFilter(zone: 4, month: 12).key,
      ),
      0,
    );
    expect(
      f.site.adapter.calls.last.uri.queryParameters['filter_by'],
      '4:t:::::12',
    );
    for (final flag in ['p', 'v', 'duration']) {
      expect(
        () => BrowseFilter.parse(BrowseFilter(zone: 4, flags: [flag]).key),
        throwsA(isA<FormatException>()),
      );
    }
    final groups = await repo.fetchBrowseTags(4);
    expect(groups.any((g) => g.id == 'duration'), false);
    expect(groups.first.items.containsKey('p'), false);
  });
  test(
    'scope mismatch is rejected and search uses anime rather than FC2',
    () async {
      final site = BrowseSite(), f = await supplement(fixture: BrowseSite());
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      final search = await repo.fetch(
        const FeedQuery(
          ContentKind.movie,
          keyword: 'fiction',
          movieSource: MovieSource.anime,
        ),
        0,
      );
      expect(search.items.single.movieCode, 'ANIME-001');
      expect(f.site.adapter.calls.last.uri.queryParameters['movie_type'], '4');
      final wrong = await supplement(fixture: site);
      site.wrongBrowseZone = true;
      final other = SupplementCatalog(
        TestCatalogRepository(),
        wrong.session,
        MemoryStore(),
      );
      addTearDown(other.dispose);
      await expectLater(
        other.fetch(
          FeedQuery(ContentKind.movie, filter: const BrowseFilter(zone: 4).key),
          0,
        ),
        throwsA(isA<CatalogFailure>()),
      );
    },
  );
  test('independent preferences restore canonical tags and preserve the old FC2 magnet preference', () async {
    SharedPreferences.setMockInitialValues({
      'library.fc2.movieRange': 'magnet',
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    expect(container.read(browseFilterProvider(3)).flags, ['m']);
    expect(container.read(browseFilterProvider(4)).conditions, isEmpty);
    await container
        .read(browseFilterProvider(3).notifier)
        .select(
          const BrowseFilter(zone: 3, flags: ['c'], tags: {'42': '虚构标签'}),
        );
    await container
        .read(browseFilterProvider(4).notifier)
        .select(const BrowseFilter(zone: 4, month: 1, sort: BrowseSort.score));
    expect(container.read(browseFilterProvider(3)).conditions, ['含字幕', '虚构标签']);
    expect(container.read(browseFilterProvider(4)).conditions, ['评分', '1 月']);
    final fresh = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(fresh.dispose);
    expect(fresh.read(browseFilterProvider(4)).month, 1);
    expect(
      jsonDecode(
        Uri.decodeComponent(
          fresh.read(browseFilterProvider(3)).key.substring(13),
        ),
      )['tags'],
      {'42': '虚构标签'},
    );
  });
}
