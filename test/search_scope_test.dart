import 'package:jnext/features/search/search_filters.dart';
import 'package:jnext/shared/widgets/filter_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';

class SearchCatalog extends TestCatalogRepository {
  final queries = <FeedQuery>[];
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    queries.add(query);
    return const ContentPage([], null);
  }
}

class OverviewCatalog extends SearchCatalog {
  final pages = <int>[];
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    queries.add(query);
    final kind = query.kind;
    final term = query.keyword;
    if (kind == ContentKind.post) {
      pages.add(page);
    } else if (term == '只有帖子') {
      return const ContentPage([], null);
    }
    return ContentPage([
      for (var i = 0; i < (term == '只有帖子' ? 2 : 8); i++)
        CatalogItem(
          id: 'row-${kind.name}-$page-$i',
          kind: kind,
          title: '$term${kind.name}-$page-$i',
          movieCode: kind == ContentKind.movie ? 'AB-${123 + i}' : null,
          subtitle: '样例',
          body: '',
        ),
    ], kind == ContentKind.post && page == 0 ? 1 : null);
  }
}

Widget app(
  SharedPreferences prefs,
  SearchCatalog catalog, {
  String initial = '/',
}) => ProviderScope(
  overrides: [
    preferencesProvider.overrideWithValue(prefs),
    localStoreProvider.overrideWithValue(MemoryStore()),
    catalogProvider.overrideWithValue(catalog),
  ],
  child: JNextApp(initialLocation: initial),
);

void main() {
  testWidgets(
    'combined results follow the term and width, reuse filtered data and keep post pagination',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 892);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final catalog = OverviewCatalog();
      await tester.pumpWidget(app(prefs, catalog, initial: '/search'));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> tab(String name) => tap(find.widgetWithText(Tab, name));
      Future<void> submit(String term) async {
        await tester.enterText(find.byType(EditableText), term);
        await tap(find.byTooltip('提交搜索'));
      }

      Offset header(String text) => tester.getTopLeft(find.text(text).last);
      await submit('样例');
      expect(header('演员').dy, lessThan(header('影片').dy));
      expect(header('影片').dy, lessThan(header('帖子').dy));
      final count = catalog.queries.length;
      for (final i in [1, 2, 3, 2, 1, 0]) {
        final tabs = tester.widget<TabBar>(find.byType(TabBar));
        await tester.drag(
          find.byType(TabBarView),
          Offset(i > tabs.controller!.index ? -300 : 300, 0),
        );
        await tester.pumpAndSettle();
        expect(tabs.controller!.index, i);
        expect(
          find.byType(SearchFilterButton),
          i == 1 ? findsOneWidget : findsNothing,
        );
      }
      expect(catalog.queries, hasLength(count));
      await tap(find.text('更多').first);
      expect(find.byType(ContentFeed), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await submit('AB-123');
      expect(header('影片').dy, lessThan(header('帖子').dy));
      expect(header('帖子').dy, lessThan(header('演员').dy));
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(header('帖子').dx, greaterThan(header('影片').dx + 600));
      await tab('影片');
      expect(
        catalog.queries
            .lastWhere((q) => q.kind == ContentKind.movie)
            .movieRange,
        MovieRange.magnet,
      );
      expect(tester.getSize(find.byType(FilterSummary)).height, 0);
      await tap(find.byTooltip('筛选影片'));
      await tap(find.text('全部影片'));
      await tap(find.text('应用'));
      expect(catalog.queries.last.movieRange, MovieRange.all);
      expect(catalog.queries, hasLength(7));
      await tab('综合');
      await tab('帖子');
      await tab('影片');
      expect(find.text('全部影片'), findsOneWidget);
      expect(catalog.pages, [0, 0]);
      await submit('只有帖子');
      expect(find.byType(ContentFeed), findsOneWidget);
      expect(find.text('影片'), findsOneWidget);
      await tap(find.text('加载更多'));
      expect(catalog.pages, [0, 0, 0, 1]);
      await tab('帖子');
      await tab('综合');
      expect(catalog.pages, [0, 0, 0, 1]);
      expect(find.text('已经到底了'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in const [
    Size(360, 800),
    Size(844, 390),
    Size(800, 1280),
    Size(1280, 800),
    Size(320, 700),
  ]) {
    testWidgets(
      'Movie link requests only movies and does not consume a forum search at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = size.width == 320
            ? 2.4
            : 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({
          'search.scope': 'forum',
          'library.movieRange': 'all',
        });
        final prefs = await SharedPreferences.getInstance();
        final catalog = SearchCatalog();
        await tester.pumpWidget(
          app(prefs, catalog, initial: '/search?q=ABP-123'),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('选择搜索范围'), findsNothing);
        expect(find.byType(MovieRangeSelect), findsNothing);
        expect(find.byType(FilterSummary), findsOneWidget);
        expect(find.text('全部影片'), findsOneWidget);
        expect(
          tester.getCenter(find.byType(TabBar)).dy,
          closeTo(tester.getCenter(find.byTooltip('筛选影片')).dy, 1),
        );
        expect(catalog.queries.single.kind, ContentKind.movie);
        expect(catalog.queries.single.movieRange, MovieRange.all);
        expect(prefs.getString('search.scope'), 'forum');
        expect(prefs.getStringList('history.search'), ['ABP-123']);
        await tester.tap(find.byTooltip('筛选影片'));
        await tester.pumpAndSettle();
        expect(find.byType(FilterPanel), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(FilterPanel),
            matching: find.text('重置'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(catalog.queries, hasLength(1));
        for (final label in ['演员', '影片', '演员', '影片']) {
          final tab = find.widgetWithText(Tab, label);
          await tester.ensureVisible(tab);
          await tester.pumpAndSettle();
          await tester.tap(tab);
          await tester.pumpAndSettle();
        }
        expect(catalog.queries.map((q) => q.kind), [
          ContentKind.movie,
          ContentKind.actress,
        ]);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final count in [0, 8, 9, 40]) {
    testWidgets(
      'recent searches expand past eight and keep all $count stored terms',
      (tester) async {
        final terms = List.generate(count, (i) => '关键词$i');
        SharedPreferences.setMockInitialValues({'history.search': terms});
        final prefs = await SharedPreferences.getInstance();
        final catalog = SearchCatalog();
        await tester.pumpWidget(app(prefs, catalog, initial: '/search'));
        await tester.pumpAndSettle();
        const toggleKey = ValueKey('history-toggle');
        final toggle = find.byKey(toggleKey);
        expect(toggle, count > 8 ? findsOneWidget : findsNothing);
        for (final term in terms.take(8)) {
          expect(find.text(term), findsOneWidget);
        }
        expect(find.text('关键词8'), findsNothing);
        if (count <= 8) return;
        expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.text(terms.last), findsOneWidget);
        expect(prefs.getStringList('history.search'), terms);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.text('关键词8'), findsNothing);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(terms.last));
        await tester.tap(find.text(terms.last));
        await tester.pumpAndSettle();
        expect(catalog.queries.first.keyword, terms.last);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(terms.last), findsOneWidget);
        expect(find.text('关键词7'), findsNothing);
        expect(prefs.getStringList('history.search')!.first, terms.last);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('清空搜索历史'));
        await tester.pumpAndSettle();
        expect(toggle, findsNothing);
        expect(find.text('还没有搜索记录'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'large history text wraps above the keyboard on a narrow screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 740);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.platformDispatcher.textScaleFactorTestValue = 2.4;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      SharedPreferences.setMockInitialValues({
        'history.search': List.generate(9, (i) => '一段很长的历史搜索关键词$i'),
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(app(prefs, SearchCatalog(), initial: '/search'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-toggle')));
      await tester.pumpAndSettle();
      final last = find.text('一段很长的历史搜索关键词8');
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy histories merge by rank once, deduplicate and clear together',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'search.scope': 'forum',
        'history.library': ['共同词', '片源历史'],
        'history.forum': ['论坛历史', '共同词'],
      });
      final prefs = await SharedPreferences.getInstance();
      final catalog = SearchCatalog();
      await tester.pumpWidget(app(prefs, catalog, initial: '/search'));
      await tester.pumpAndSettle();
      expect(find.text('共同词'), findsOneWidget);
      expect(find.text('论坛历史'), findsOneWidget);
      expect(find.text('片源历史'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      await tester.enterText(find.byType(EditableText), '输入中');
      await tester.pumpAndSettle();
      expect(catalog.queries, isEmpty);
      await tester.tap(find.text('论坛历史'));
      await tester.pumpAndSettle();
      expect(
        catalog.queries.map((q) => q.kind),
        unorderedEquals(ContentKind.values),
      );
      expect(catalog.queries.every((q) => q.keyword == '论坛历史'), isTrue);
      expect(find.text('没有找到相关内容'), findsOneWidget);
      expect(prefs.getStringList('history.search'), ['论坛历史', '共同词', '片源历史']);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清空搜索历史'));
      await tester.pumpAndSettle();
      expect(find.text('还没有搜索记录'), findsOneWidget);
      expect(prefs.getStringList('history.search'), isEmpty);
      expect(prefs.containsKey('history.forum'), isFalse);
      expect(prefs.containsKey('history.library'), isFalse);
    },
  );
}
