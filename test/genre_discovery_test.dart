import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/library/genre_selection.dart';
import 'package:jnext/features/library/genre_movies_page.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browse_test.dart';
import 'discovery_ui_test.dart' show tap;
import 'javbus_test.dart' show client;
import 'supplement_test.dart' show supplement;
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';
import 'taxonomy_flow_test.dart' show adapter;

Future<void> bus(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool failDirectory = false,
  String location = '/genre/javbus:genre:daily?title=日常',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = JavbusCatalogRepository(
    MemoryStore(),
    client: client(adapter()),
  );
  addTearDown(repo.client.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (failDirectory)
          genreDirectoryProvider.overrideWith(
            (ref, scope) async =>
                throw const CatalogFailure('fixture unavailable'),
          ),
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(repo.store),
        catalogProvider.overrideWithValue(repo),
        catalogMediaLoaderProvider.overrideWithValue(
          (_, _) async =>
              throw const CatalogFailure('fixture image unavailable'),
        ),
      ],
      child: JNextApp(initialLocation: location),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('reused classification route binds the new category and source', (
    tester,
  ) async {
    await bus(tester);
    final router = GoRouter.of(tester.element(find.byType(GenreMoviesPage)));
    router.go('/genre/javbus:genre:story?title=剧情');
    await tester.pumpAndSettle();
    expect(
      tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
      'javbus:genre:story',
    );
    router.go('/genre/javdb:genre:42:0?title=分类');
    await tester.pumpAndSettle();
    expect(find.text('分类影片 · DB'), findsOneWidget);
    expect(find.text('账号状态已变化，请重新进入'), findsOneWidget);
    expect(find.text('分类影片 · Bus'), findsNothing);
    await tap(tester, find.byType(BackButton));
    expect(find.byType(GenreMoviesPage), findsNothing);
    expect(find.byType(ModuleHeader), findsOneWidget);
  });

  test(
    'scoped IDs bind names to sources and canonicalize combination order',
    () {
      final bus = GenreSelection.entry(
        'javbus:genre:daily',
        '日常',
      ).withTags({'story': '剧情', 'daily': '日常'});
      expect(bus.filter, 'javbus:genre:daily-story');
      expect(bus.withTags({}).filter, isNull);
      for (final zone in [0, 3]) {
        final selection = GenreSelection.entry(
          'javdb:genre:42:$zone',
          '同名分类',
        ).withTags({'43': '另一个分类', '42': '同名分类'});
        final query = BrowseFilter.parse(selection.filter!);
        expect(query.zone, zone);
        expect(query.apiZone.index, zone);
        expect(query.tags.keys, ['42', '43']);
        expect(BrowseFilter.parse(selection.withTags({}).filter!).zone, zone);
      }
      expect(
        () => GenreSelection.entry('javdb:genre:42:4', '旧分区'),
        throwsA(isA<CatalogFailure>()),
      );
      expect(
        () => GenreSelection(scope: 'bus', tags: {'../': 'bad'}),
        throwsFormatException,
      );
    },
  );

  test('DB taxonomy retains actual category groups and excludes duration', () {
    final groups = BrowseTagGroup.parse([
      for (final group in ['play_method', 'category', 'duration'])
        {
          'category_id': group,
          'category': '虚构分组',
          'tags': [
            {'id': '44', 'name': '虚构分类'},
          ],
        },
    ]);
    expect(groups.map((g) => g.id), ['play_method', 'category']);
  });

  testWidgets(
    'Bus detail tags enter classification; draft cancel, search, apply, return and reset',
    (tester) async {
      await bus(tester, location: '/item/javbus:movie:DEMO-001');
      await tester.scrollUntilVisible(
        find.widgetWithText(ContentTag, '剧情'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, find.widgetWithText(ContentTag, '剧情'));
      expect(find.text('分类影片 · Bus'), findsOneWidget);
      await tap(tester, find.text('剧情'));
      await tap(tester, find.widgetWithText(ContentTag, '日常'));
      await tap(tester, find.byTooltip('关闭筛选'));
      expect(find.text('剧情'), findsOneWidget);
      expect(find.text('剧情 · 日常'), findsNothing);
      await tap(tester, find.text('剧情'));
      await tap(tester, find.widgetWithText(ContentTag, '日常'));
      await tester.enterText(find.byType(TextField), '不存在');
      await tester.pumpAndSettle();
      expect(find.text('已选'), findsOneWidget);
      expect(find.widgetWithText(ContentTag, '日常'), findsOneWidget);
      await tap(tester, find.text('应用'));
      expect(find.text('剧情 · 日常'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ContentFeed)),
      );
      final repo = container.read(catalogProvider) as JavbusCatalogRepository;
      final query = tester.widget<ContentFeed>(find.byType(ContentFeed)).query;
      expect(query.filter, 'javbus:genre:daily-demo');
      // Both page matching and its parsed next link retain the complete combination.
      final first = (await tester.runAsync(() => repo.fetch(query, 0)))!;
      expect(first.nextUrl!.path, '/genre/daily-demo/7');
      expect(
        (await tester.runAsync(
          () => repo.fetch(query, 1, pageUrl: first.nextUrl),
        ))!.items,
        isNotEmpty,
      );
      await tap(tester, find.byType(ItemCard).first);
      await tap(tester, find.byType(BackButton));
      expect(find.text('剧情 · 日常'), findsOneWidget);
      await tap(tester, find.text('重置'));
      expect(find.text('全部影片'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed taxonomy keeps the selected condition editable and retryable',
    (tester) async {
      await bus(tester, failDirectory: true);
      await tap(tester, find.text('日常'));
      expect(find.text('分类加载失败，已选条件保留'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      await tap(tester, find.widgetWithText(ContentTag, '日常'));
      await tap(tester, find.text('应用'));
      expect(find.text('全部影片'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final zone in [0, 3]) {
    testWidgets(
      'DB zone $zone applies two tags and pagination without Bus fallback; logout rejects draft',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final f = (await tester.runAsync(
          () => supplement(fixture: BrowseSite()),
        ))!;
        final base = OrdinaryCatalog();
        final repo = SupplementCatalog(base, f.session, MemoryStore());
        addTearDown(repo.dispose);
        await mount(
          tester,
          session: f.session,
          catalog: repo,
          prefs: prefs,
          store: MemoryStore(),
          location: '/genre/javdb:genre:42:$zone?title=虚构标签',
        );
        expect(find.text('分类影片 · DB'), findsOneWidget);
        await tap(tester, find.text('虚构标签'));
        await tap(tester, find.widgetWithText(ContentTag, '虚构标签二'));
        await tap(tester, find.text('应用'));
        final query = tester
            .widget<ContentFeed>(find.byType(ContentFeed))
            .query;
        expect(BrowseFilter.parse(query.filter!).tags.keys, ['42', '43']);
        final page2 = await tester.runAsync(() => repo.fetch(query, 1));
        expect(page2!.items, isNotEmpty);
        final last = f.site.adapter.calls.lastWhere(
          (r) => r.uri.path == '/api/v1/movies/tags',
        );
        expect(last.uri.queryParameters['filter_by'], '$zone:t::42,43:::');
        expect(last.uri.queryParameters['page'], '2');
        expect(base.queries, isEmpty);
        await tap(tester, find.text('虚构标签 · 虚构标签二'));
        final before = f.site.adapter.calls.length;
        await tester.runAsync(f.session.logout);
        await settle(tester);
        expect(find.text('账号状态已变化，请关闭后重试'), findsOneWidget);
        await tap(tester, find.byTooltip('关闭筛选'));
        expect(find.text('账号状态已变化，请重新进入'), findsOneWidget);
        expect(find.byType(ItemCard), findsNothing);
        expect(f.site.adapter.calls.length, before);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [
    const Size(320, 700),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'classification sheet fits $size at large font with keyboard and native back',
      (tester) async {
        await bus(tester, size: size, scale: 1.3);
        await tap(tester, find.text('日常'));
        final field = find.byType(TextField);
        await tester.showKeyboard(field);
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.enterText(field, '剧情');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tap(tester, find.text('应用'));
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tap(tester, find.text('日常'));
        await tap(tester, find.widgetWithText(ContentTag, '剧情与旅行'));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('日常'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
