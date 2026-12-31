import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/browse_state.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/library/bus_genres.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'browse_test.dart';
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'support.dart';

class TailSite extends BrowseSite {
  String mode = 'empty';
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (r.uri.path == '/api/v1/movies/tags') {
      return jsonBody({
        'current_page': 1,
        'movies': mode == 'empty'
            ? []
            : mode == 'malformed'
            ? {}
            : [movie()],
      });
    }
    return super.respond(r);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final legacy in [null, 'all', 'magnet', 'invalid']) {
    test(
      'Bus and DB read the legacy range $legacy and then save independently',
      () async {
        SharedPreferences.setMockInitialValues({'library.movieRange': ?legacy});
        final prefs = await SharedPreferences.getInstance();
        ProviderContainer open() {
          final c = ProviderContainer(
            overrides: [preferencesProvider.overrideWithValue(prefs)],
          );
          addTearDown(c.dispose);
          return c;
        }

        final first = open();
        final bus = legacy == 'all' ? MovieRange.all : MovieRange.magnet;
        final db = legacy == 'magnet' ? MovieRange.magnet : MovieRange.all;
        expect(first.read(movieRangeProvider), bus);
        expect(first.read(dbMovieRangeProvider), db);
        expect(first.read(fc2MovieRangeProvider), MovieRange.all);
        final changed = bus == MovieRange.all
            ? MovieRange.magnet
            : MovieRange.all;
        await first.read(movieRangeProvider.notifier).select(changed);
        final second = open();
        expect(second.read(movieRangeProvider), changed);
        expect(second.read(dbMovieRangeProvider), db);
        await second
            .read(browseFilterProvider(0).notifier)
            .select(
              BrowseFilter(
                zone: 0,
                flags: db == MovieRange.magnet ? [] : ['m'],
              ),
            );
        final third = open();
        expect(third.read(movieRangeProvider), changed);
        expect(third.read(dbMovieRangeProvider), isNot(db));
        expect(third.read(fc2MovieRangeProvider), MovieRange.all);
        expect(prefs.getString('library.movieRange'), legacy);
      },
    );
  }

  test('canonical magnet range synchronizes both directions and retains tags/date/sort', () async {
    SharedPreferences.setMockInitialValues({
      'browse.3': const BrowseFilter(
        zone: 3,
        flags: ['m', 'c'],
        tags: {'42': '分类'},
        year: 2025,
        sort: BrowseSort.score,
      ).key,
    });
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(c.dispose);
    expect(c.read(fc2MovieRangeProvider), MovieRange.magnet);
    expect(c.read(browseFilterProvider(3)).flags, contains('m'));
    await c.read(fc2MovieRangeProvider.notifier).select(MovieRange.all);
    final filter = c.read(browseFilterProvider(3));
    expect(filter.flags, ['c']);
    expect(filter.tags, {'42': '分类'});
    expect(filter.year, 2025);
    expect(filter.sort, BrowseSort.score);
    await c
        .read(browseFilterProvider(3).notifier)
        .select(filter.copyWith(flags: ['m', 'i']));
    expect(c.read(fc2MovieRangeProvider), MovieRange.magnet);
    expect(c.read(movieRangeProvider), MovieRange.magnet);
    expect(c.read(dbMovieRangeProvider), MovieRange.all);
    final fresh = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(fresh.dispose);
    expect(fresh.read(browseFilterProvider(3)).tags, {'42': '分类'});
    await fresh.read(dbMovieRangeProvider.notifier).select(MovieRange.magnet);
    expect(fresh.read(browseFilterProvider(0)).flags, ['m']);
  });
  test(
    'explicit canonical preference wins over legacy browse magnet',
    () async {
      SharedPreferences.setMockInitialValues({
        'library.fc2.movieRange': 'all',
        'browse.3': const BrowseFilter(zone: 3, flags: ['m']).key,
      });
      final c = ProviderContainer(
        overrides: [
          preferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(browseFilterProvider(3)).flags, isEmpty);
    },
  );
  test('Bus taxonomy rollback preserves previous scope when entity selection fails', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(c.dispose);
    await c.read(busGenresProvider.notifier).select({'3': '分类'});
    await expectLater(
      c
          .read(busGenresProvider.notifier)
          .select({}, beforePublish: () async => throw StateError('fixture')),
      throwsStateError,
    );
    expect(c.read(busGenresProvider).filter, 'javbus:genre:3');
    final fresh = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(fresh.dispose);
    expect(fresh.read(busGenresProvider).tags, {'3': '分类'});
  });
  test('only confirmed empty tail tolerates reset current_page', () async {
    final site = TailSite(), f = await supplement(fixture: TailSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final q = FeedQuery(
      ContentKind.movie,
      filter: const BrowseFilter(zone: 3).key,
    );
    expect((await repo.fetch(q, 1)).nextPage, isNull);
    final other = await supplement(fixture: site);
    final checked = SupplementCatalog(
      TestCatalogRepository(),
      other.session,
      MemoryStore(),
    );
    addTearDown(checked.dispose);
    site.mode = 'nonempty';
    await expectLater(checked.fetch(q, 1), throwsA(isA<CatalogFailure>()));
    site.mode = 'malformed';
    await expectLater(checked.fetch(q, 1), throwsA(anything));
  });
  for (final zone in [0, 3]) {
    test('DB $zone maker keeps filters and server sort across pages', () async {
      final f = await supplement(fixture: BrowseSite());
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      final maker = BrowseFilter(
        zone: zone,
        entity: const BrowseEntity('maker', 'sample', '制作商'),
        flags: ['m', 'c'],
        tags: {'43': '标签二', '42': '标签一'},
      );
      for (final sort in [
        BrowseSort.release,
        BrowseSort.oldest,
        BrowseSort.score,
      ]) {
        final query = FeedQuery(
          ContentKind.movie,
          filter: maker.copyWith(sort: sort).key,
        );
        for (final page in [0, 1]) {
          await repo.fetch(query, page);
          final params = f.site.adapter.calls.last.uri.queryParameters;
          expect(params['filter_by'], '$zone:m:sample:c,m::');
          expect(params['filter_by_tags'], '42,43');
          expect(
            params['sort_by'],
            sort == BrowseSort.score ? 'score' : 'release',
          );
          expect(
            params['order_by'],
            sort == BrowseSort.oldest ? 'asc' : 'desc',
          );
          expect(params['page'], '${page + 1}');
        }
      }
      for (final invalid in [
        maker.copyWith(year: 2025),
        maker.copyWith(flags: ['s']),
        maker.copyWith(sort: BrowseSort.hit),
      ]) {
        expect(() => BrowseFilter.parse(invalid.key), throwsFormatException);
      }
    });
  }

  test('entity query preserves tested m/c tags and series score; rejects untested combinations', () async {
    final f = await supplement(fixture: BrowseSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final value = BrowseFilter(
      zone: 0,
      entity: const BrowseEntity('series', 'sample', '系列'),
      flags: ['m', 'c'],
      tags: {'42': '分类'},
      sort: BrowseSort.score,
    );
    await repo.fetch(FeedQuery(ContentKind.movie, filter: value.key), 0);
    final request = f.site.adapter.calls.last;
    expect(request.uri.queryParameters['filter_by'], '0:s:sample:c,m::');
    expect(request.uri.queryParameters['filter_by_tags'], '42');
    expect(request.uri.queryParameters['sort_by'], 'score');
    for (final invalid in [
      value.copyWith(year: 2025),
      value.copyWith(flags: ['s']),
      value.copyWith(sort: BrowseSort.hit),
      BrowseFilter(zone: 3, entity: value.entity),
      const BrowseFilter(
        zone: 3,
        entity: BrowseEntity('actor', 'sample', '演员'),
      ),
    ]) {
      expect(() => BrowseFilter.parse(invalid.key), throwsFormatException);
    }
  });
}
