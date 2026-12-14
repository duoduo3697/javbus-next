import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/app_menu.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browse_test.dart';
import 'discovery_ui_test.dart' show tap;
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';

class UnifiedSearchSite extends BrowseSite {
  bool failAnime = false, wrongAnime = false;
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (r.uri.path == '/api/v2/search') {
      final zone = r.uri.queryParameters['movie_type'];
      if (zone == '4' && failAnime) {
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        );
      }
      return jsonBody({
        'movies': r.uri.queryParameters['page'] == '1'
            ? [
                movie(
                  zone == '0' || wrongAnime
                      ? 'normal1'
                      : zone == '3'
                      ? 'sample'
                      : 'anime1',
                ),
              ]
            : [],
        'current_page': int.parse(r.uri.queryParameters['page']!),
      });
    }
    return super.respond(r);
  }
}

class SearchBase extends OrdinaryCatalog {
  @override
  CatalogItem? find(String id) =>
      id == OrdinaryCatalog.item.id ? OrdinaryCatalog.item : null;
}

Future<void> category(WidgetTester tester, String text) async {
  await tap(tester, find.byTooltip('影片范围'));
  await tap(
    tester,
    find.descendant(
      of: find.byType(AppMenuList<MovieSearchType>),
      matching: find.text(text),
    ),
  );
}

void main() {
  test('scoped supplementary search keeps type, page and magnet range; rejects wrong scope', () async {
    final site = UnifiedSearchSite(), store = MemoryStore();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(SearchBase(), f.session, store);
    addTearDown(repo.dispose);
    for (final zone in [0, 3, 4]) {
      final page = await repo.fetch(
        FeedQuery(
          ContentKind.movie,
          keyword: 'fiction',
          filter: 'javdb:search:$zone',
          movieRange: MovieRange.magnet,
        ),
        0,
      );
      expect(
        page.items.single.resolvedMovieSource,
        zone == 0
            ? MovieSource.regular
            : zone == 3
            ? MovieSource.fc2
            : MovieSource.anime,
      );
      final params = site.adapter.calls.last.uri.queryParameters;
      expect(params['movie_type'], '$zone');
      expect(params['movie_filter_by'], 'magnets');
      expect(params['page'], '1');
      expect(
        (await repo.fetch(
          FeedQuery(
            ContentKind.movie,
            keyword: 'fiction',
            filter: 'javdb:search:$zone',
          ),
          1,
        )).nextPage,
        isNull,
      );
    }
    site.wrongAnime = true;
    await expectLater(
      repo.fetch(
        const FeedQuery(
          ContentKind.movie,
          keyword: 'fiction',
          filter: 'javdb:search:4',
        ),
        0,
      ),
      throwsA(isA<CatalogFailure>()),
    );
    await expectLater(
      repo.fetch(
        const FeedQuery(
          ContentKind.movie,
          keyword: 'fiction',
          filter: 'javdb:search:2',
        ),
        0,
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });

  for (final size in [
    const Size(320, 700),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'one movie search, three categories, stable detail and source hiding at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = size.width == 320
            ? 2.4
            : 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({
          'theme': size.width < 800 ? 'dark' : 'light',
        });
        final prefs = await SharedPreferences.getInstance();
        final f = (await tester.runAsync(
          () => supplement(fixture: UnifiedSearchSite()),
        ))!;
        final base = SearchBase(), store = MemoryStore();
        final repo = SupplementCatalog(base, f.session, store);
        addTearDown(repo.dispose);
        await mount(
          tester,
          session: f.session,
          catalog: repo,
          prefs: prefs,
          store: store,
          location: '/search?q=DEMO-001',
        );
        expect(tester.takeException(), isNull, reason: 'initial search');
        final grid = tester.widget<ItemGrid>(find.byType(ItemGrid));
        expect(grid.items.length, 3);
        expect(grid.items.map((i) => i.resolvedMovieSource).toSet(), {
          MovieSource.regular,
          MovieSource.fc2,
          MovieSource.anime,
        });
        expect(
          base.queries.where((q) => q.kind == ContentKind.movie).length,
          1,
        );
        expect(
          f.site.adapter.calls
              .where((r) => r.uri.path == '/api/v2/search')
              .map((r) => r.uri.queryParameters['movie_type'])
              .toSet(),
          {'0', '3', '4'},
        );
        await tap(
          tester,
          find
              .descendant(
                of: find.byType(ItemCard).first,
                matching: find.byType(Text),
              )
              .first,
        );
        expect(tester.takeException(), isNull, reason: 'opened detail');
        expect(
          tester.widget<MovieDetail>(find.byType(MovieDetail)).item.id,
          OrdinaryCatalog.item.id,
        );
        GoRouter.of(tester.element(find.byType(MovieDetail))).pop();
        await settle(tester);
        final calls = f.site.adapter.calls.length;
        await tap(tester, find.widgetWithText(Tab, '演员'));
        await tap(tester, find.widgetWithText(Tab, '影片'));
        expect(f.site.adapter.calls.length, calls);
        expect(tester.widget<ItemGrid>(find.byType(ItemGrid)).items.length, 3);
        expect(tester.takeException(), isNull, reason: 'actor tabs');
        await category(tester, '动漫');
        expect(tester.takeException(), isNull, reason: 'category menu');
        expect(
          tester
              .widget<ItemGrid>(find.byType(ItemGrid))
              .items
              .single
              .resolvedMovieSource,
          MovieSource.anime,
        );
        await tap(
          tester,
          find
              .descendant(
                of: find.byType(ItemCard).first,
                matching: find.byType(Text),
              )
              .first,
        );
        expect(tester.takeException(), isNull, reason: 'opened detail');
        expect(
          tester.widget<MovieDetail>(find.byType(MovieDetail)).item.id,
          'javdb:movie:anime1',
        );
        GoRouter.of(tester.element(find.byType(MovieDetail))).pop();
        await settle(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MovieRangeSelect)),
        );
        expect(container.read(movieRangeProvider), MovieRange.all);
        await tester.tap(find.byType(EditableText).first);
        tester.view.viewInsets = FakeViewPadding(
          bottom: size.height < 500 ? 250 : 280,
        );
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'search keyboard');
        tester.view.resetViewInsets();
        FocusManager.instance.primaryFocus?.unfocus();
        await settle(tester);
        await tester.runAsync(f.session.logout);
        await settle(tester);
        expect(find.byType(AppMenuSelect<MovieSearchType>), findsNothing);
        expect(find.textContaining('JavDB'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'partial success stays visible and retry does not repeat successful source',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final site = UnifiedSearchSite()..failAnime = true;
      final f = (await tester.runAsync(() => supplement(fixture: site)))!;
      final base = SearchBase(), store = MemoryStore();
      final repo = SupplementCatalog(base, f.session, store);
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
        location: '/search?q=DEMO-001',
      );
      expect(tester.widget<ItemGrid>(find.byType(ItemGrid)).items.length, 2);
      expect(find.textContaining('部分结果加载失败'), findsOneWidget);
      final successes = site.adapter.calls
          .where(
            (r) =>
                r.uri.path == '/api/v2/search' &&
                r.uri.queryParameters['movie_type'] != '4',
          )
          .length;
      site.failAnime = false;
      await tap(tester, find.text('重试'));
      expect(tester.widget<ItemGrid>(find.byType(ItemGrid)).items.length, 3);
      expect(
        site.adapter.calls
            .where(
              (r) =>
                  r.uri.path == '/api/v2/search' &&
                  r.uri.queryParameters['movie_type'] != '4',
            )
            .length,
        successes,
      );
      expect(base.queries.where((q) => q.kind == ContentKind.movie).length, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
