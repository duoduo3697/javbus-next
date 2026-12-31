import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/features/library/movie_date_groups.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/filter_panel.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'browse_test.dart';
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'discovery_ui_test.dart' show tap;
import 'support.dart';

class ActorFilterSite extends BrowseSite {
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (!denied && !offline && r.uri.path == '/api/v1/actors/person') {
      return jsonBody({
        'actor': {
          'id': 'person',
          'type': 0,
          'name': '虚构演员',
          'videos_count': 321,
        },
        'filter_tags': [
          for (final e in BrowseFilter.actorFlagLabels.entries)
            {'id': e.key, 'name': e.value},
        ],
        'tags': [
          {'id': '42', 'name': '虚构分类', 'videos_count': 187},
          {'id': '28', 'name': '单体作品', 'videos_count': 100},
          {'id': '43', 'name': '另一分类', 'videos_count': '12'},
          {'id': '44', 'name': '无计数分类'},
          {'id': '45', 'name': '无效计数分类', 'videos_count': -1},
        ],
      });
    }
    return super.respond(r);
  }
}

Future<ActorFilterSite> mountActorFilters(
  WidgetTester tester, {
  bool dark = false,
}) async {
  SharedPreferences.setMockInitialValues({'theme': dark ? 'dark' : 'light'});
  final prefs = await SharedPreferences.getInstance();
  final site = ActorFilterSite();
  final f = (await tester.runAsync(() => supplement(fixture: site)))!;
  final repo = SupplementCatalog(OrdinaryCatalog(), f.session, MemoryStore());
  addTearDown(repo.dispose);
  await mount(
    tester,
    session: f.session,
    catalog: repo,
    prefs: prefs,
    store: MemoryStore(),
    location: '/item/javdb:actress:person:0',
  );
  expect(find.byType(ActressDetail), findsOneWidget);
  return site;
}

void main() {
  test('actor query transports native combinations and both count sorts on every page', () async {
    final f = await supplement(fixture: ActorFilterSite());
    final repo = SupplementCatalog(OrdinaryCatalog(), f.session, MemoryStore());
    addTearDown(repo.dispose);
    final actor = (await repo.load('javdb:actress:person:0'))!;
    final options = actor.actressInfo!.workOptions!;
    expect(options.flags.keys, containsAll(['p', 'k', 's', 'm', 'l', 'c']));
    expect(options.genres.map((g) => g.count), [187, 100, 12, null, null]);
    final restored = CacheSnapshots.decodeItem(CacheSnapshots.item(actor));
    expect(restored.actressInfo!.workOptions!.genres.map((g) => g.count), [
      187,
      100,
      12,
      null,
      null,
    ]);
    expect(restored.actressInfo!.workOptions!.flags, options.flags);
    final legacy = CacheSnapshots.item(actor);
    (legacy['actress'] as Map).remove('workOptions');
    expect(CacheSnapshots.decodeItem(legacy).actressInfo!.workOptions, isNull);
    for (final sort in [BrowseSort.wantWatch, BrowseSort.watched]) {
      final filter = BrowseFilter(
        zone: 0,
        entity: const BrowseEntity('actor', 'person', '虚构演员'),
        flags: const ['p', 'k', 's', 'm', 'l', 'c'],
        tags: const {'42': '虚构分类', '43': '另一分类'},
        sort: sort,
      );
      final query = FeedQuery(ContentKind.movie, filter: filter.key);
      final start = f.site.adapter.calls.length;
      await repo.fetch(query, 0);
      await repo.fetch(query, 1);
      final calls = f.site.adapter.calls
          .skip(start)
          .where((r) => r.uri.path == '/api/v1/movies/tags')
          .toList();
      expect(calls.length, 2);
      for (var i = 0; i < 2; i++) {
        final p = calls[i].uri.queryParameters;
        expect(p['filter_by'], '0:a:person:c,k,l,m,p,s::');
        expect(p['filter_by_tags'], '42,43');
        expect(
          p['sort_by'],
          sort == BrowseSort.wantWatch ? 'want_watch_count' : 'watched_count',
        );
        expect(p['page'], '${i + 1}');
      }
    }
    for (final invalid in [
      const BrowseFilter(
        zone: 3,
        entity: BrowseEntity('actor', 'person', '演员'),
      ),
      const BrowseFilter(
        zone: 0,
        entity: BrowseEntity('actor', 'person', '演员'),
        flags: ['i'],
      ),
      const BrowseFilter(
        zone: 0,
        entity: BrowseEntity('actor', 'person', '演员'),
        year: 2026,
      ),
      const BrowseFilter(zone: 3, flags: ['k']),
      const BrowseFilter(zone: 0, flags: ['l']),
      const BrowseFilter(zone: 0, sort: BrowseSort.watched),
    ]) {
      expect(() => BrowseFilter.parse(invalid.key), throwsFormatException);
    }
  });

  testWidgets(
    'actor panel shows counts only in category chips; draft cancel, apply, reset and actual query reload',
    (tester) async {
      final site = await mountActorFilters(tester);
      expect(find.byType(MovieDateGroups), findsNothing);
      expect(find.byType(ItemGrid), findsOneWidget);
      final before = tester
          .widget<ContentFeed>(find.byType(ContentFeed))
          .query
          .filter;
      expect(find.byType(MovieRangeSelect), findsNothing);
      expect(
        tester.getSize(find.byType(FilterSummary, skipOffstage: false)).height,
        0,
      );
      await tap(tester, find.byTooltip('筛选影片'));
      expect(find.byType(FilterPanel), findsOneWidget);
      final counted = tester.widget<ContentTag>(
        find.widgetWithText(ContentTag, '虚构分类'),
      );
      expect(counted.count, 187);
      expect(
        tester
            .widget<ContentTag>(find.widgetWithText(ContentTag, '无计数分类'))
            .count,
        isNull,
      );
      expect(find.text('187'), findsOneWidget);
      expect(find.widgetWithText(ContentTag, '单体作品'), findsOneWidget);
      expect(
        tester
            .widget<ContentTag>(find.widgetWithText(ContentTag, '单体作品'))
            .count,
        100,
      );
      await tap(tester, find.widgetWithText(ContentTag, '单体作品'));
      expect(find.text('LTX'), findsNothing);
      await tap(tester, find.widgetWithText(ContentTag, 'LTX破解可播放'));
      await tap(tester, find.byTooltip('关闭筛选'));
      expect(
        tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
        before,
      );
      await tap(tester, find.byTooltip('筛选影片'));
      await tap(tester, find.widgetWithText(ContentTag, 'LTX破解可播放'));
      await tap(tester, find.widgetWithText(ContentTag, '含LTX破解磁链'));
      await tap(tester, find.widgetWithText(ContentTag, '含磁链'));
      await tap(tester, find.widgetWithText(ContentTag, '虚构分类'));
      await tap(tester, find.widgetWithText(ContentTag, '单体作品'));
      expect(find.widgetWithText(ContentTag, '发行日期从新到旧'), findsOneWidget);
      await tap(tester, find.text('想看人数'));
      await tap(tester, find.text('应用'));
      final after = BrowseFilter.parse(
        tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter!,
      );
      expect(after.flags, containsAll(['k', 'l', 'm', 's']));
      expect(after.tags, {'42': '虚构分类'});
      expect(after.sort, BrowseSort.wantWatch);
      expect(find.text('187'), findsNothing);
      expect(find.byType(MovieRangeSelect), findsNothing);
      expect(
        site.adapter.calls
            .where((r) => r.uri.path == '/api/v1/movies/tags')
            .last
            .uri
            .queryParameters['filter_by'],
        '0:a:person:k,l,m,s::',
      );
      await tap(tester, find.byTooltip('筛选影片'));
      await tap(tester, find.text('重置').last);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(
        BrowseFilter.parse(
          tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter!,
        ).flags,
        contains('k'),
      );
      await tap(tester, find.text('重置').last);
      expect(
        tester.getSize(find.byType(FilterSummary, skipOffstage: false)).height,
        0,
      );
      expect(
        ProviderScope.containerOf(tester.element(find.byType(ActressDetail)))
            .read(dbMovieRangeProvider),
        MovieRange.all,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ActressDetail)),
      );
      site.denied = true;
      await tester.runAsync(() async {
        await container.read(supplementSessionProvider)!.verify();
      });
      await settle(tester);
      expect(find.byType(ContentFeed), findsNothing);
      expect(container.read(supplementSessionProvider)!.available, false);
      expect(find.text('虚构演员'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
