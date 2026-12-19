import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/javdb/actor_browse_page.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'actor_browse_test.dart';
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  testWidgets(
    'actor modes draft without loading, retain expanded results and open shared detail',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(
        () => supplement(fixture: ActorBrowseSite()),
      ))!;
      final base = OrdinaryCatalog(), store = MemoryStore();
      final repo = SupplementCatalog(base, f.session, store);
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
      );
      await tap(tester, find.text('演员'));
      expect(find.text('新人'), findsOneWidget);
      expect(find.text('月排名'), findsOneWidget);
      expect(find.textContaining('FANZA'), findsNothing);
      expect(
        f.site.adapter.calls.where(
          (r) => r.uri.path == '/api/v1/actors/recommend',
        ),
        hasLength(1),
      );
      expect(
        f.site.adapter.calls.where(
          (r) => r.uri.path == '/api/v1/rankings/actors',
        ),
        isEmpty,
      );
      final firstGrid = find.byKey(const ValueKey('actors-group-newcomers'));
      expect(tester.widget<ItemGrid>(firstGrid).items, hasLength(3));
      await tap(tester, find.byKey(const ValueKey('actors-expand-newcomers')));
      expect(tester.widget<ItemGrid>(firstGrid).items, hasLength(9));
      await tap(tester, find.text('有码'));
      await tap(tester, find.text('演员'));
      expect(tester.widget<ItemGrid>(firstGrid).items, hasLength(9));
      expect(
        f.site.adapter.calls.where(
          (r) => r.uri.path == '/api/v1/actors/recommend',
        ),
        hasLength(1),
      );
      await tap(tester, find.byTooltip('切换演员浏览方式'));
      await tap(tester, find.widgetWithText(ContentTag, '演员月榜'));
      await tap(tester, find.byTooltip('关闭筛选'));
      expect(find.text('新人'), findsOneWidget);
      expect(prefs.getString('actors.browseMode'), null);
      await tap(tester, find.byTooltip('切换演员浏览方式'));
      await tap(tester, find.widgetWithText(ContentTag, '演员月榜'));
      expect(find.widgetWithText(ContentTag, '日榜'), findsNothing);
      await tap(tester, find.text('应用'));
      expect(find.text('演员月榜 · 30 位'), findsOneWidget);
      expect(find.text('第 1 名'), findsOneWidget);
      expect(prefs.getString('actors.browseMode'), 'monthly');
      await tap(tester, find.text('虚构演员 1').first);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '演员资料',
        ),
        findsWidgets,
      );
      GoRouter.of(
        tester.element(
          find
              .byWidgetPredicate(
                (widget) =>
                    widget is Semantics && widget.properties.label == '演员资料',
              )
              .first,
        ),
      ).pop();
      await settle(tester);
      expect(find.text('第 1 名'), findsOneWidget);
      await tap(tester, find.byTooltip('切换演员浏览方式'));
      await tap(tester, find.widgetWithText(ContentTag, '推荐'));
      await tap(tester, find.text('应用'));
      expect(tester.widget<ItemGrid>(firstGrid).items, hasLength(9));
      expect(find.text('第 1 名'), findsNothing);
      expect(
        f.site.adapter.calls.where(
          (r) => r.uri.path == '/api/v1/actors/recommend',
        ),
        hasLength(1),
      );
      await tap(tester, find.byTooltip('切换演员浏览方式'));
      await tap(tester, find.widgetWithText(ContentTag, '演员目录'));
      await tap(tester, find.text('应用'));
      expect(base.queries.any((q) => q.kind.name == 'actress'), true);
      await tester.runAsync(f.session.logout);
      await settle(tester);
      expect(find.byTooltip('切换演员浏览方式'), findsNothing);
      expect(find.text('新人'), findsNothing);
      expect(find.text('第 1 名'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'recommendation refresh preserves visible content on failure and recovers by pull',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(
        () => supplement(fixture: ActorBrowseSite()),
      ))!;
      final store = MemoryStore();
      final repo = SupplementCatalog(OrdinaryCatalog(), f.session, store);
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
      );
      await tap(tester, find.text('演员'));
      final indicator = find.descendant(
        of: find.byType(ActorBrowsePanel),
        matching: find.byType(RefreshIndicator),
      );
      f.site.offline = true;
      await tester.runAsync(
        tester.widget<RefreshIndicator>(indicator).onRefresh,
      );
      await settle(tester);
      expect(find.text('虚构演员 1'), findsOneWidget);
      expect(find.text('暂时没有推荐演员'), findsNothing);
      expect(f.session.available, true);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('暂时无法连接，请检查网络'), findsNothing);
      f.site.offline = false;
      final before = f.site.adapter.calls.length;
      await tester.drag(
        find.descendant(
          of: find.byType(ActorBrowsePanel),
          matching: find.byType(CustomScrollView),
        ),
        const Offset(0, 400),
      );
      await settle(tester);
      expect(f.site.adapter.calls.length, before + 1);
      expect(find.text('虚构演员 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'landscape fits complete small groups and rotation preserves an expanded group',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(
        () => supplement(fixture: ActorBrowseSite()),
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
      await tap(tester, find.text('演员'));
      expect(
        find.byKey(const ValueKey('actors-expand-newcomers')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('actors-expand-monthly')), findsNothing);
      final recommended = find.byKey(
        const ValueKey('actors-group-recommended'),
      );
      expect(tester.widget<ItemGrid>(recommended).items, hasLength(10));
      tester.view.physicalSize = const Size(390, 844);
      await settle(tester);
      await tap(tester, find.byKey(const ValueKey('actors-expand-newcomers')));
      final scroll = find.descendant(
        of: find.byType(ActorBrowsePanel),
        matching: find.byType(CustomScrollView),
      );
      await tester.drag(scroll, const Offset(0, -200));
      await settle(tester);
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(of: scroll, matching: find.byType(Scrollable))
                .first,
          )
          .position
          .pixels;
      await tap(tester, find.byTooltip('切换演员浏览方式'));
      await tap(tester, find.widgetWithText(ContentTag, '演员月榜'));
      await tap(tester, find.text('应用'));
      await tap(tester, find.byTooltip('切换演员浏览方式'));
      await tap(tester, find.widgetWithText(ContentTag, '推荐'));
      await tap(tester, find.text('应用'));
      final restored = tester
          .state<ScrollableState>(
            find
                .descendant(of: scroll, matching: find.byType(Scrollable))
                .first,
          )
          .position
          .pixels;
      expect(restored, closeTo(position, 1));
      expect(
        tester
            .widget<ItemGrid>(
              find.byKey(const ValueKey('actors-group-newcomers')),
            )
            .items,
        hasLength(9),
      );
      expect(
        f.site.adapter.calls.where(
          (r) => r.uri.path == '/api/v1/actors/recommend',
        ),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(320, 700),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'actor recommendation layout and sheet fit $size dark=$dark enlarged text',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          SharedPreferences.setMockInitialValues({
            'theme': dark ? 'dark' : 'light',
          });
          final prefs = await SharedPreferences.getInstance();
          final f = (await tester.runAsync(
            () => supplement(fixture: ActorBrowseSite()),
          ))!;
          final store = MemoryStore(),
              repo = SupplementCatalog(
                OrdinaryCatalog(),
                f.session,
                MemoryStore(),
              );
          addTearDown(repo.dispose);
          await mount(
            tester,
            session: f.session,
            catalog: repo,
            prefs: prefs,
            store: store,
          );
          await tap(tester, find.text('演员'));
          final grid = tester.widget<ItemGrid>(
            find.byKey(const ValueKey('actors-group-newcomers')),
          );
          expect(grid.items.length, lessThanOrEqualTo(9));
          final avatar = find.descendant(
            of: find.byType(ItemCard).first,
            matching: find.byType(ClipRRect),
          );
          expect(tester.getSize(avatar.first), const Size(80, 80));
          await tap(tester, find.byTooltip('切换演员浏览方式'));
          await tap(tester, find.widgetWithText(ContentTag, '演员月榜'));
          await tap(tester, find.text('应用'));
          expect(find.text('第 1 名'), findsOneWidget);
          expect(find.text('演员月榜 · 30 位'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
