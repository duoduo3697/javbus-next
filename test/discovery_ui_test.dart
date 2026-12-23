import 'package:material_ui/material_ui.dart'
    show Semantics, Size, Tab, TabBar, ValueKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jnext/shared/widgets/app_panel.dart';
import 'package:jnext/features/javdb/discovery_filter.dart';
import 'package:jnext/features/javdb/discovery_page.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'discovery_test.dart';
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await settle(tester);
}

class SavedOrdinaryCatalog extends OrdinaryCatalog {
  @override
  CatalogItem? find(String id) =>
      id == OrdinaryCatalog.item.id ? OrdinaryCatalog.item : null;
}

void main() {
  testWidgets(
    'ordinary supplementary favorites merge by number and expose separate account records',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(
        () => supplement(fixture: RankingSite()),
      ))!;
      final store = MemoryStore();
      final repo = SupplementCatalog(SavedOrdinaryCatalog(), f.session, store);
      addTearDown(repo.dispose);
      final page = (await tester.runAsync(
        () => repo.fetch(
          FeedQuery(ContentKind.movie, filter: const DiscoveryFilter().key),
          0,
        ),
      ))!;
      await store.setFavorite(
        OrdinaryCatalog.item.id,
        true,
        summary: OrdinaryCatalog.item,
      );
      await store.setFavorite(
        page.items.first.id,
        true,
        owner: f.session.owner!,
        summary: page.items.first,
      );
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
        location: '/favorites',
      );
      final grid = tester.widget<ItemGrid>(find.byType(ItemGrid).first);
      expect(grid.items.length, 1);
      expect(find.text('2 条收藏'), findsOneWidget);
      await tap(tester, find.byType(ItemCard).first);
      expect(find.text('收藏记录'), findsOneWidget);
      expect(find.text('想看'), findsOneWidget);
      expect(find.text('片源库收藏'), findsOneWidget);
      expect(find.byType(FavoriteButton), findsNWidgets(2));
      expect(find.byType(AppPanelHeader), findsOneWidget);
      await tap(tester, find.byTooltip('关闭'));
      expect(find.text('收藏记录'), findsNothing);
      expect(find.text('2 条收藏'), findsOneWidget);
      // Viewing the chooser must never submit a collection write.
      expect(f.site.adapter.calls.where((r) => r.method != 'GET'), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'discovery is a conditional library subtab with drafted left filters and shared detail',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(
        () => supplement(fixture: RankingSite()),
      ))!;
      final store = MemoryStore(),
          repo = SupplementCatalog(OrdinaryCatalog(), f.session, MemoryStore());
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
      );
      await tap(tester, find.text('发现'));
      expect(find.text('影片排行'), findsOneWidget);
      expect(find.text('重置'), findsNothing);
      expect(find.text('虚构普通影片 normal1'), findsWidgets);
      await tap(tester, find.byTooltip('筛选发现'));
      await tap(tester, find.widgetWithText(ContentTag, '播放排行'));
      expect(find.widgetWithText(ContentTag, 'FC2'), findsNothing);
      await tap(tester, find.widgetWithText(ContentTag, '月榜'));
      await tap(tester, find.byTooltip('关闭筛选'));
      expect(find.text('影片排行'), findsOneWidget);
      await tap(tester, find.byTooltip('筛选发现'));
      await tap(tester, find.widgetWithText(ContentTag, '播放排行'));
      await tap(tester, find.widgetWithText(ContentTag, '月榜'));
      await tap(tester, find.text('应用'));
      expect(find.text('播放排行'), findsOneWidget);
      expect(find.text('重置'), findsOneWidget);
      await tap(tester, find.text('虚构普通影片 normal1').first);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '影片详情',
        ),
        findsOneWidget,
      );
      final context = tester.element(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '影片详情',
        ),
      );
      GoRouter.of(context).pop();
      await settle(tester);
      expect(find.text('播放排行'), findsOneWidget);
      await tap(tester, find.text('重置'));
      expect(find.text('影片排行'), findsOneWidget);
      await tester.runAsync(f.session.logout);
      await settle(tester);
      expect(find.text('发现'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(320, 700),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets('discovery and favorite sheets fit $size and scaled text', (
      tester,
    ) async {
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
        () => supplement(fixture: RankingSite()),
      ))!;
      final store = MemoryStore(),
          repo = SupplementCatalog(OrdinaryCatalog(), f.session, MemoryStore());
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
      );
      await tap(tester, find.text('发现'));
      await tap(tester, find.byTooltip('筛选发现'));
      final left = tester.getTopLeft(find.text('筛选')).dx;
      final wide = size.shortestSide >= 600;
      for (final (title, label) in [
        ('栏目', '每周推荐'),
        ('范围', '有码'),
        ('周期', '日榜'),
      ]) {
        final x = tester.getTopLeft(find.text(title)).dx;
        expect(
          x,
          wide && title == '范围' ? greaterThan(left + 200) : closeTo(left, 1),
        );
        expect(
          tester.getTopLeft(find.widgetWithText(ContentTag, label)).dx,
          closeTo(x, 1),
        );
      }
      await tap(tester, find.widgetWithText(ContentTag, 'Top 250'));
      expect(find.widgetWithText(ContentTag, '日榜'), findsNothing);
      await tap(tester, find.widgetWithText(ContentTag, '按年份'));
      await tap(tester, find.text('应用'));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DiscoveryFeed)),
      );
      expect(
        container.read(discoveryFilterProvider).kind,
        DiscoveryKind.top250,
      );
      expect(container.read(discoveryFilterProvider).year, DateTime.now().year);
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('收藏').last);
      expect(find.byTooltip('筛选收藏'), findsNothing);
      await tap(tester, find.widgetWithText(Tab, 'FC2'));
      final favorites = tester.widget<TabBar>(
        find.byKey(const ValueKey('favorite-categories')),
      );
      expect(favorites.controller!.index, 1);
      expect(find.widgetWithText(Tab, '动漫'), findsNothing);
      expect(find.text('重置'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
