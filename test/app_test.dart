import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/profile/site_daily_check.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';
import 'fixture_catalog.dart';

class _DailyCheck extends SiteDailyCheck {
  int starts = 0;

  @override
  String? build() {
    starts++;
    return null;
  }

  void report(String message) => state = message;
}

class CountingCatalog extends FixtureCatalogRepository {
  final requests = <ContentKind, int>{};
  int genres = 0;
  final summaryReads = <List<String>>[];
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) {
    requests.update(query.kind, (n) => n + 1, ifAbsent: () => 1);
    return super.fetch(query, page, pageUrl: pageUrl);
  }

  @override
  Future<List<CatalogGenre>> fetchGenres() {
    genres++;
    return super.fetchGenres();
  }

  @override
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  }) {
    summaryReads.add(ids.toList());
    return super.summaries(ids, decoded: decoded);
  }
}

Future<void> launch(
  WidgetTester tester, {
  Size size = const Size(412, 892),
  String? mainEntry,
  FixtureCatalogRepository? repository,
  MemoryStore? store,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({'mainEntry': ?mainEntry});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store ?? MemoryStore()),
        catalogProvider.overrideWithValue(
          repository ?? FixtureCatalogRepository(),
        ),
      ],
      child: const JNextApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'startup tasks run eagerly without rebuilding the app for each result',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final daily = _DailyCheck();
      final sync = Completer<Map<ContentKind, String>>();
      var syncs = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(MemoryStore()),
            catalogProvider.overrideWithValue(FixtureCatalogRepository()),
            siteDailyCheckProvider.overrideWith(() => daily),
            loginFavoriteSyncProvider.overrideWith((ref) {
              syncs++;
              return sync.future;
            }),
          ],
          child: const JNextApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect((daily.starts, syncs), (1, 1));
      MaterialApp root() =>
          tester.widget<MaterialApp>(find.byType(MaterialApp));
      final first = root();
      daily.report('核对中');
      await tester.pump();
      final checking = root();
      daily.report('已核对');
      await tester.pump();
      final checked = root();
      sync.complete({});
      await tester.pumpAndSettle();
      expect([checking, checked, root()], everyElement(same(first)));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(JNextApp)),
      );
      expect(container.read(siteDailyCheckProvider), '已核对');
      expect(container.read(loginFavoriteSyncProvider).requireValue, isEmpty);
      await container.read(themeProvider.notifier).select(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(root().themeMode, ThemeMode.dark);
      expect(root().theme, same(first.theme));
      expect(root().darkTheme, same(first.darkTheme));
      expect((daily.starts, syncs), (1, 1));
    },
  );

  testWidgets(
    'library and favorite category switches preserve loaded data and scroll',
    (tester) async {
      final repo = CountingCatalog(), store = MemoryStore();
      for (final kind in ContentKind.values) {
        final item = repo.items.firstWhere((item) => item.kind == kind);
        await store.setFavorite(item.id, true, summary: item);
      }
      await launch(tester, repository: repo, store: store);
      final movies = find.byKey(const PageStorageKey('movies'));
      await tester.drag(movies, const Offset(0, -500));
      await tester.pumpAndSettle();
      final before = tester
          .state<ScrollableState>(
            find
                .descendant(of: movies, matching: find.byType(Scrollable))
                .first,
          )
          .position
          .pixels;
      ModuleHeader header() =>
          tester.widget<ModuleHeader>(find.byType(ModuleHeader));
      for (final tab in ['演员', '有码', '演员', '有码']) {
        await tester.tap(find.text(tab).last);
        await tester.pump();
        final selected = header();
        await tester.pumpAndSettle();
        expect(
          header(),
          same(selected),
          reason: 'no second update after the animation',
        );
      }
      expect(repo.requests[ContentKind.movie], 1);
      expect(repo.requests[ContentKind.actress], 1);
      expect(repo.genres, 0);
      expect(
        tester
            .state<ScrollableState>(
              find
                  .descendant(of: movies, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .pixels,
        before,
      );
      await tester.tap(find.text('收藏').last);
      await tester.pumpAndSettle();
      expect(repo.summaryReads, [
        [repo.items.firstWhere((item) => item.kind == ContentKind.movie).id],
      ]);
      final visited = {'影片'};
      for (final tab in ['演员', '帖子', '影片', '帖子', '演员', '影片']) {
        final previous = header();
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        if (!visited.add(tab)) expect(header(), same(previous));
      }
      // Other categories are lazy; revisiting a loaded tab must not reread it.
      expect(repo.summaryReads, [
        for (final kind in ContentKind.values)
          [repo.items.firstWhere((item) => item.kind == kind).id],
      ]);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(JNextApp)),
      );
      await c
          .read(favoritesProvider.notifier)
          .toggle(repo.items.first.id, value: false);
      await tester.pumpAndSettle();
      expect(repo.summaryReads, hasLength(3));
      await c
          .read(favoritesProvider.notifier)
          .toggle(repo.items.first.id, item: repo.items.first, value: true);
      await tester.pumpAndSettle();
      expect(repo.summaryReads.skip(3), [
        [repo.items.first.id],
      ]);
      await tester.tap(find.text('片源库').last);
      await tester.pumpAndSettle();
      expect(repo.requests[ContentKind.movie], 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'favorites is a restorable fourth root and root changes save their paths',
    (tester) async {
      await launch(tester, mainEntry: '/favorites');
      expect(find.byKey(const ValueKey('favorite-categories')), findsOneWidget);
      expect(find.byKey(const ValueKey('account-area')), findsNothing);
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-area')), findsOneWidget);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(JNextApp)),
      );
      expect(c.read(preferencesProvider).getString('mainEntry'), '/me');
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(c.read(preferencesProvider).getString('mainEntry'), '/favorites');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('system bar icons follow the resolved app theme', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(JNextApp)),
    );
    Future<void> check(ThemeMode mode, Brightness foreground) async {
      await container.read(themeProvider.notifier).select(mode);
      await tester.pumpAndSettle();
      final style = tester
          .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first,
          )
          .value;
      expect(style.statusBarIconBrightness, foreground);
      expect(style.systemNavigationBarIconBrightness, foreground);
    }

    await check(ThemeMode.light, Brightness.dark);
    await check(ThemeMode.dark, Brightness.light);
    await check(ThemeMode.system, Brightness.light);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await check(ThemeMode.system, Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'phone: detail, favorite, branch restoration, search stack and persisted appearance',
    (tester) async {
      await launch(tester);
      expect(find.widgetWithText(Tab, '类型'), findsNothing);
      await tester.tap(find.byType(ItemCard).first);
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '影片详情',
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byTooltip('收藏'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('你好，访客'), findsOneWidget);
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(find.byType(ItemCard), findsOneWidget);
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('账号与设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(find.text('跟随系统'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('片源库'));
      await tester.pumpAndSettle();
      expect(
        find.text('林间'),
        findsWidgets,
      ); // Previously selected actress tab survived.
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '日落');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ItemCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
      expect(find.byType(ItemCard), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('large text retains readable cards and profile settings', (
    tester,
  ) async {
    await launch(tester, size: const Size(360, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('账号与设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(find.text('跟随系统'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'profile collapse remains while switching personal content tabs',
    (tester) async {
      await launch(tester);
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      final tab = find.widgetWithText(Tab, '主题');
      final before = tester.getTopLeft(tab).dy;
      await tester.drag(find.byType(NestedScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();
      final after = tester.getTopLeft(tab).dy;
      expect(after, lessThan(before - 80));
      expect(find.byTooltip('账号与设置'), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, '回复'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.widgetWithText(Tab, '回复')).dy,
        closeTo(after, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
