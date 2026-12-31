import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/supplement_favorites.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browse_test.dart';
import 'discovery_ui_test.dart' show tap;
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';

class FavoriteSite extends BrowseSite {
  bool omitType = true, failClassification = false;
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (r.uri.path == '/api/v2/users/review_movies') {
      return jsonBody({
        'movies': r.uri.queryParameters['page'] == '1'
            ? [
                for (final id in ['normal1', 'sample', 'anime1'])
                  {...movie(id)}
                    ..removeWhere((k, _) => omitType && k == 'type'),
              ]
            : [],
      });
    }
    if (failClassification && r.uri.path.startsWith('/api/v4/movies/')) {
      throw DioException(
        requestOptions: r,
        type: DioExceptionType.connectionError,
      );
    }
    return super.respond(r);
  }
}

void main() {
  test('category survives full and summary caches; old FC2 numbers remain identifiable', () async {
    final f = await supplement(fixture: FavoriteSite());
    final store = MemoryStore();
    final item = SupplementCatalog.movie(
      f.site.movie('anime1'),
      fc2Only: false,
    );
    expect(item.movieSource, MovieSource.anime);
    expect(
      CacheSnapshots.decodeItem(CacheSnapshots.item(item)).movieSource,
      MovieSource.anime,
    );
    await store.setFavorite(
      item.id,
      true,
      owner: f.session.owner!,
      summary: item,
    );
    final repo = SupplementCatalog(OrdinaryCatalog(), f.session, store);
    addTearDown(repo.dispose);
    expect((await repo.summary(item.id))!.movieSource, MovieSource.anime);
    final old = Map<String, dynamic>.from(CacheSnapshots.item(item))
      ..remove('movieSource');
    expect(CacheSnapshots.decodeItem(old).movieSource, isNull);
    expect(
      SupplementCatalog.movie(f.site.movie()).resolvedMovieSource,
      MovieSource.fc2,
    );
  });

  test(
    'manual sync uses confirmed history even before the first favorite sync',
    () async {
      final site = FavoriteSite();
      final f = await supplement(fixture: site);
      final store = MemoryStore();
      final repo = SupplementCatalog(OrdinaryCatalog(), f.session, store);
      addTearDown(repo.dispose);
      final item = SupplementCatalog.movie(
        site.movie('normal1'),
        fc2Only: false,
      );
      await store.visit(item.id, 'movie', summary: item);
      final c = ProviderContainer(
        overrides: [
          supplementSessionProvider.overrideWithValue(f.session),
          localStoreProvider.overrideWithValue(store),
          catalogProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(c.dispose);
      expect(await c.read(supplementSavedProvider.future), isEmpty);
      await c.read(supplementSavedProvider.notifier).refresh();
      expect(
        site.adapter.calls
            .where((r) => r.uri.path.startsWith('/api/v4/movies/'))
            .single
            .uri
            .path,
        '/api/v4/movies/anime1',
      );
      expect(c.read(supplementSavedProvider).requireValue.first.id, item.id);
    },
  );

  test('manual sync resolves unknown categories once and preserves old records on failure', () async {
    final site = FavoriteSite();
    final f = await supplement(fixture: site);
    final store = MemoryStore();
    final repo = SupplementCatalog(OrdinaryCatalog(), f.session, store);
    addTearDown(repo.dispose);
    final container = ProviderContainer(
      overrides: [
        supplementSessionProvider.overrideWithValue(f.session),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    expect(await container.read(supplementSavedProvider.future), isEmpty);
    final sync = container.read(supplementSavedProvider.notifier);
    await sync.refresh();
    final items = await container.read(supplementSavedProvider.future);
    expect(items.map((i) => i.movieSource), [
      MovieSource.regular,
      MovieSource.fc2,
      MovieSource.anime,
    ]);
    final detailReads = site.adapter.calls
        .where((r) => r.uri.path.startsWith('/api/v4/movies/'))
        .length;
    expect(detailReads, 2);
    await sync.refresh();
    expect(
      site.adapter.calls
          .where((r) => r.uri.path.startsWith('/api/v4/movies/'))
          .length,
      detailReads,
    );
    // Simulate pre-classification summaries without deleting favorite identities.
    for (final item in items) {
      final key = 'catalog-summary/${item.id}';
      final row = jsonDecode(store.values[key]!) as Map<String, dynamic>;
      row.remove('movieSource');
      store.values[key] = jsonEncode(row);
    }
    site.failClassification = true;
    await expectLater(sync.refresh(), throwsA(isA<CatalogFailure>()));
    expect(
      await store.favorites(owner: f.session.owner!),
      items.map((i) => i.id).toSet(),
    );
    expect((await container.read(supplementSavedProvider.future)).length, 3);
    expect(site.adapter.calls.where((r) => r.method != 'GET'), isEmpty);
  });

  for (final size in [
    const Size(320, 700),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'separate favorite tabs, horizontal navigation and expiry at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = size.width == 320
            ? 2
            : 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({
          'theme': size.width < 800 ? 'dark' : 'light',
        });
        final prefs = await SharedPreferences.getInstance();
        final f = (await tester.runAsync(
          () => supplement(fixture: FavoriteSite()),
        ))!;
        final store = MemoryStore();
        for (final id in ['normal1', 'sample', 'anime1']) {
          final item = SupplementCatalog.movie(
            f.site.movie(id),
            fc2Only: false,
          );
          await store.setFavorite(
            item.id,
            true,
            owner: f.session.owner!,
            summary: item,
          );
        }
        final repo = SupplementCatalog(OrdinaryCatalog(), f.session, store);
        addTearDown(repo.dispose);
        await mount(
          tester,
          session: f.session,
          catalog: repo,
          prefs: prefs,
          store: store,
          location: '/favorites',
        );
        final tabsFinder = find.byKey(const ValueKey('favorite-categories'));
        final tabs = tester.widget<TabBar>(tabsFinder);
        final firstTab = tester.getRect(find.widgetWithText(Tab, '有码'));
        final lastTab = tester.getRect(find.widgetWithText(Tab, '图片'));
        if (size.width >= 800) {
          expect(
            (firstTab.left + lastTab.right) / 2,
            closeTo(size.width / 2, 1),
          );
        } else {
          expect(firstTab.left, closeTo(20, 1));
          expect(lastTab.right, greaterThan(size.width - 56));
        }
        expect(tabs.tabs.map((w) => (w as Tab).text), [
          '有码',
          'FC2',
          '演员',
          '帖子',
          '图片',
        ]);
        List<String> ids() => tester
            .widget<ItemGrid>(find.byType(ItemGrid).first)
            .items
            .map((i) => i.id)
            .toList();
        expect(ids(), ['javdb:movie:normal1']);
        await tap(tester, find.widgetWithText(Tab, 'FC2'));
        expect(ids(), ['javdb:movie:sample']);
        expect(find.widgetWithText(Tab, '动漫'), findsNothing);
        expect(find.byTooltip('筛选收藏'), findsNothing);
        expect(find.text('重置'), findsNothing);
        expect(find.byTooltip('搜索'), findsOneWidget);
        tabs.controller!.animateTo(4);
        await settle(tester);
        final lastRect = tester.getRect(find.widgetWithText(Tab, '图片'));
        expect(lastRect.left, greaterThanOrEqualTo(56));
        expect(lastRect.right, lessThanOrEqualTo(size.width - 56));
        await tester.drag(find.byType(TabBarView), Offset(size.width * .7, 0));
        await settle(tester);
        expect(tabs.controller!.index, 3);
        tabs.controller!.animateTo(1);
        await settle(tester);
        await tester.runAsync(f.session.logout);
        await settle(tester);
        final remaining = tester.widget<TabBar>(tabsFinder);
        expect(remaining.tabs.map((w) => (w as Tab).text), [
          '影片',
          '演员',
          '帖子',
          '图片',
        ]);
        expect(remaining.controller!.index, 0);
        expect(tester.takeException(), isNull);
        expect(f.site.adapter.calls.where((r) => r.method != 'GET'), isEmpty);
      },
    );
  }
}
