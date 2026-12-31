import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/features/search/search_page.dart';
import 'package:jnext/features/javdb/supplement_page.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/features/javdb/supplement_session.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/app_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';
import 'supplement_test.dart' show supplement;

class OrdinaryCatalog extends TestCatalogRepository {
  final queries = <FeedQuery>[];
  static const item = CatalogItem(
    id: 'javbus:movie:DEMO-001',
    kind: ContentKind.movie,
    title: '原有影片',
    subtitle: 'DEMO-001',
    body: '',
    movieCode: 'DEMO-001',
    releaseDate: '2026-12-01',
  );
  @override
  Future<ContentPage> fetch(FeedQuery q, int page, {Uri? pageUrl}) async {
    queries.add(q);
    return ContentPage(
      q.kind == ContentKind.movie && page == 0 ? [item] : [],
      null,
    );
  }
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Future<void> mount(
  WidgetTester tester, {
  required SupplementSession session,
  required CatalogRepository catalog,
  required SharedPreferences prefs,
  required MemoryStore store,
  String location = '/',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(catalog),
        supplementSessionProvider.overrideWithValue(session),
        catalogMediaLoaderProvider.overrideWithValue(
          (_, _, _) async => base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
          ),
        ),
      ],
      child: JNextApp(initialLocation: location),
    ),
  );
  await settle(tester);
}

void main() {
  testWidgets(
    'login controls reveal FC2 only after confirmation, and logout removes all extra selectors',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final f = await supplement(restore: false),
          store = MemoryStore(),
          base = OrdinaryCatalog();
      final repo = SupplementCatalog(base, f.session, store);
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
      );
      expect(find.text('原有影片'), findsOneWidget);
      expect(find.textContaining('JavDB'), findsNothing);
      expect(find.text('发现'), findsNothing);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is IconButton && (w.tooltip?.startsWith('筛选影片') ?? false),
        ),
      );
      await settle(tester);
      expect(find.text('FC2'), findsNothing);
      await tester.tap(find.byTooltip('关闭筛选'));
      await settle(tester);
      await tester.tap(find.text('我的').last);
      await settle(tester);
      await tester.tap(find.byTooltip('账号与设置'));
      await settle(tester);
      await tester.tap(find.text('补充资源'));
      await settle(tester);
      expect(find.byType(SupplementPage), findsOneWidget);
      expect(find.textContaining('JavDB'), findsOneWidget);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'fixture-user');
      await tester.enterText(fields.at(1), 'fixture-password');
      await tester.enterText(fields.at(2), 'abc');
      await tester.ensureVisible(find.text('登录').last);
      await tester.tap(find.text('登录').last);
      await settle(tester);
      expect(f.session.available, true);
      expect(find.text('已登录'), findsOneWidget);
      await tester.tap(find.text('返回片源库'));
      await settle(tester);
      await tester.ensureVisible(find.text('FC2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FC2'));
      await settle(tester);
      expect(find.text('虚构影片'), findsWidgets);
      expect(find.textContaining('JavDB'), findsNothing);
      await tester.runAsync(() => f.session.logout());
      await settle(tester);
      expect(find.text('原有影片'), findsOneWidget);
      expect(find.text('虚构影片'), findsNothing);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is IconButton && (w.tooltip?.startsWith('筛选影片') ?? false),
        ),
      );
      await settle(tester);
      expect(find.text('FC2'), findsNothing);
    },
  );

  testWidgets(
    'guest FC2 search never loads site results or shares site history',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'history.search': ['站内历史'],
      });
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(() => supplement()))!;
      final store = MemoryStore(), base = OrdinaryCatalog();
      final repo = SupplementCatalog(base, f.session, store);
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
        location: '/search',
      );
      Navigator.of(tester.element(find.byType(SearchPage))).push(
        MaterialPageRoute<void>(
          builder: (_) => const SearchPage(
            initialMovieSource: MovieSource.fc2,
            fc2Only: true,
          ),
        ),
      );
      await settle(tester);
      expect(find.text('站内历史'), findsNothing);
      await tester.enterText(find.byType(EditableText), 'FC2-PPV-1234567');
      await tester.tap(find.byTooltip('提交搜索'));
      await settle(tester);
      expect(find.byType(TabBar), findsNothing);
      expect(base.queries, isEmpty);
      expect(
        f.site.adapter.calls
            .where((r) => r.uri.path == '/api/v2/search')
            .map((r) => r.uri.queryParameters['movie_type']),
        ['3'],
      );
      expect(prefs.getStringList('history.fc2'), ['FC2-PPV-1234567']);
      expect(prefs.getStringList('history.search'), ['站内历史']);
    },
  );

  testWidgets(
    'FC2 search preserves its query and opens the shared detail without changing library source',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'library.source': 'regular'});
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(() => supplement()))!,
          store = MemoryStore(),
          base = OrdinaryCatalog();
      final repo = SupplementCatalog(base, f.session, store);
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
        location: '/search?source=fc2',
      );
      expect(find.text('搜索影片、演员、帖子'), findsOneWidget);
      await tester.enterText(
        find.byType(EditableText).first,
        'FC2-PPV-1234567',
      );
      await tester.tap(find.byTooltip('提交搜索'));
      await settle(tester);
      expect(f.site.adapter.calls.last.uri.queryParameters['movie_type'], '3');
      await tester.ensureVisible(find.text('虚构影片').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('虚构影片').first);
      await settle(tester);
      expect(find.byType(MovieDetail), findsOneWidget);
      expect(find.text('评分'), findsNothing);
      expect(find.text('评论'), findsNothing);
      GoRouter.of(tester.element(find.byType(MovieDetail))).pop();
      await settle(tester);
      expect(find.byType(EditableText), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'FC2-PPV-1234567',
      );
      expect(prefs.getString('library.source'), 'regular');
      await tester.runAsync(() => f.session.logout());
      await settle(tester);
      expect(find.byType(AppMenuSelect<MovieSearchType>), findsNothing);
      expect(find.textContaining('JavDB'), findsNothing);
    },
  );

  for (final setup in [
    (size: const Size(390, 844), scale: 1.0, dark: false),
    (size: const Size(844, 390), scale: 1.3, dark: true),
    (size: const Size(800, 1280), scale: 1.3, dark: true),
    (size: const Size(1280, 800), scale: 1.3, dark: false),
    (size: const Size(320, 700), scale: 2.0, dark: false),
  ]) {
    testWidgets(
      'supplement login, filters and shared detail fit ${setup.size}, scale ${setup.scale}',
      (tester) async {
        tester.view.physicalSize = setup.size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = setup.scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({
          'theme': setup.dark ? 'dark' : 'light',
          'library.source': 'fc2',
        });
        final prefs = await SharedPreferences.getInstance();
        final f = (await tester.runAsync(() => supplement()))!,
            store = MemoryStore(),
            base = OrdinaryCatalog();
        final repo = SupplementCatalog(base, f.session, store);
        addTearDown(repo.dispose);
        await mount(
          tester,
          session: f.session,
          catalog: repo,
          prefs: prefs,
          store: store,
        );
        await tester.ensureVisible(find.text('FC2'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('FC2'));
        await settle(tester);
        await tester.tap(find.byTooltip('筛选FC2'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('可播放'), findsNothing);
        expect(find.text('时长'), findsNothing);
        await tester.tap(find.byTooltip('关闭筛选'));
        await settle(tester);
        await tester.ensureVisible(find.text('虚构影片').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('虚构影片').first);
        await settle(tester);
        expect(find.byType(MovieDetail), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await settle(tester);
        await tester.runAsync(() => f.session.logout());
        await mount(
          tester,
          session: f.session,
          catalog: repo,
          prefs: prefs,
          store: store,
          location: '/me/supplement',
        );
        await tester.showKeyboard(find.byType(TextFormField).at(2));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await settle(tester);
      },
    );
  }
}
