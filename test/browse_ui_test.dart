import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/javdb/browse_page.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/shared/widgets/app_menu.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browse_test.dart';
import 'discovery_ui_test.dart' show tap;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';

void main() {
  testWidgets(
    'four tabs keep basic FC2 filtering with classification available only in detail',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final f = (await tester.runAsync(
        () => supplement(fixture: BrowseSite()),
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
      final header = tester.widget<ModuleHeader>(find.byType(ModuleHeader));
      expect(header.tabs, ['发现', '有码', 'FC2', '演员']);
      await tap(tester, find.text('FC2'));
      expect(find.text('虚构影片'), findsWidgets);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ModuleHeader)),
      );
      await tap(tester, find.byTooltip('筛选FC2'));
      expect(find.text('可播放'), findsNothing);
      expect(find.textContaining('45分钟'), findsNothing);
      await tap(tester, find.widgetWithText(ContentTag, '已有磁力'));
      await tap(tester, find.widgetWithText(ContentTag, '含字幕'));
      await tap(tester, find.widgetWithText(AppMenuSelect<BrowseSort>, '最新发行'));
      await tap(tester, find.text('热度').last);
      await tester.runAsync(() => container.read(browseTagsProvider(3).future));
      await settle(tester);
      await tap(tester, find.widgetWithText(AppMenuSelect<String>, '全部年份'));
      await tap(tester, find.text('2025 年').last);
      await tap(tester, find.widgetWithText(AppMenuSelect<String>, '全部月份'));
      await tap(tester, find.text('1 月').last);
      expect(find.byType(TextField), findsOneWidget);
      expect(container.read(browseFilterProvider(3)).conditions, isEmpty);
      await tap(tester, find.text('应用'));
      expect(
        container.read(browseFilterProvider(3)).conditions,
        containsAll(['已有磁力', '含字幕', '热度', '2025 年', '1 月']),
      );
      final fields = f.site.adapter.calls
          .lastWhere((r) => r.uri.path == '/api/v1/movies/tags')
          .uri
          .queryParameters;
      expect(fields['filter_by'], '3:t:c,m::2025::1');
      expect(fields['sort_by'], 'hit');
      expect(find.text('动漫'), findsNothing);
      await tap(tester, find.byTooltip('搜索'));
      await tester.enterText(find.byType(EditableText).first, 'fiction');
      await tap(tester, find.byTooltip('提交搜索'));
      expect(
        f.site.adapter.calls
            .lastWhere((r) => r.uri.path == '/api/v2/search')
            .uri
            .queryParameters['movie_type'],
        '3',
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
    testWidgets(
      'scrollable tabs, content swipe and filter keyboard fit $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = size.width == 320
            ? 2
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
          () => supplement(fixture: BrowseSite()),
        ))!;
        final repo = SupplementCatalog(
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
          store: MemoryStore(),
        );
        final firstTab = tester.getRect(find.widgetWithText(Tab, '发现'));
        final lastTab = tester.getRect(find.widgetWithText(Tab, '演员'));
        if (size.width >= 800) {
          expect(
            (firstTab.left + lastTab.right) / 2,
            closeTo(size.width / 2, 1),
          );
        } else {
          expect(firstTab.left, closeTo(72, 1));
          expect(lastTab.right, greaterThan(firstTab.right));
        }
        await tap(tester, find.text('演员'));
        final bounds = tester.getRect(find.text('演员'));
        expect(bounds.left, greaterThanOrEqualTo(56));
        expect(bounds.right, lessThanOrEqualTo(size.width - 56));
        await tester.drag(
          find.byType(TabBarView).first,
          Offset(size.width * .9, 0),
        );
        await settle(tester);
        final header = tester.widget<ModuleHeader>(find.byType(ModuleHeader));
        expect(header.controller!.index, 2);
        await tap(tester, find.text('FC2'));
        await tap(tester, find.byTooltip('筛选FC2'));
        expect(find.text('可播放'), findsNothing);
        expect(find.text('时长'), findsNothing);
        await tap(tester, find.text('应用'));
        tester.view.resetViewInsets();
        await settle(tester);
        expect(tester.takeException(), isNull);
        await tester.runAsync(f.session.logout);
        await settle(tester);
        expect(tester.widget<ModuleHeader>(find.byType(ModuleHeader)).tabs, [
          '有码',
          '演员',
        ]);
        expect(find.text('原有影片'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
