import 'weekly_recommendations_ui_test.dart'
    show mountWeekly, expectWeeklyContract;

import 'package:jnext/shared/widgets/app_panel.dart';
import 'package:jnext/features/javdb/discovery_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/browse_page.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/features/library/bus_genres.dart';
import 'package:jnext/features/library/library_filter_sheet.dart';
import 'package:jnext/features/library/genre_movies_page.dart';
import 'package:jnext/features/library/library_page.dart';
import 'package:jnext/features/library/actress_detail.dart';

import 'actor_work_filters_test.dart' show mountActorFilters;
import 'actor_favorite_test.dart' show mountBusActor;

import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/filter_panel.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'browse_test.dart';
import 'discovery_ui_test.dart' show tap;
import 'genre_discovery_test.dart' show bus;
import 'maker_follows_ui_test.dart' show mountMakerLibrary;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';

/// Governing rules: docs/ui-guidelines.md#界面去重与筛选契约.
/// These assertions inspect production pages, not replacement test layouts.
void expectResultContract(WidgetTester tester, {required bool active}) {
  if (find.byType(MovieCollectionPage).evaluate().isNotEmpty ||
      find.byType(GenreMoviesPage).evaluate().isNotEmpty ||
      find.byType(ActressDetail).evaluate().isNotEmpty) {
    final back = tester.getRect(find.byType(BackButton));
    final filter = tester.getRect(find.byTooltip('筛选影片'));
    expect(back.left, lessThan(filter.left));
    expect(
      back.right,
      lessThanOrEqualTo(
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
      ),
    );
    expect(filter.left, greaterThanOrEqualTo(back.right));
    expect(
      filter.left,
      greaterThanOrEqualTo(
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
      ),
      reason: '分类结果左侧仅返回，筛选保留在右侧',
    );
    expect(back.width, greaterThanOrEqualTo(48));
    expect(filter.width, greaterThanOrEqualTo(48));
  }
  final feed = find.byType(ContentFeed).first;
  final summary = find.descendant(
    of: feed,
    matching: find.byType(FilterSummary),
  );
  expect(
    tester.widget<ContentFeed>(feed).movieControls,
    anyOf(isA<FilterSummary>(), isA<LibraryFilterSummary>()),
    reason: '页面不得用私有 Column/Row 重新拼装第二条工具栏',
  );
  expect(summary.evaluate().length, lessThanOrEqualTo(1));
  if (active) expect(summary, findsOneWidget, reason: '范围与其他条件必须共用唯一摘要');
  expect(
    find.descendant(of: feed, matching: find.byType(MovieRangeSelect)),
    findsNothing,
    reason: '禁止另加独立全部／磁力横栏',
  );
  if (active) {
    expect(
      tester.getSize(summary).height,
      lessThanOrEqualTo(56),
      reason: '放大字体和长条件仍保持单行横滑',
    );
    expect(
      find.descendant(
        of: summary,
        matching: find.byIcon(FLucideIcons.chevronDown),
      ),
      findsNWidgets(tester.widget<FilterSummary>(summary).conditions.length),
      reason: '每个已应用分组都是独立的快捷入口',
    );
    expect(
      find.descendant(of: summary, matching: find.text('重置')),
      findsOneWidget,
    );
    for (final text in tester.widgetList<Text>(
      find.descendant(of: summary, matching: find.byType(Text)),
    )) {
      if (text.data != '重置') expect(text.maxLines, 1);
    }
  } else {
    if (summary.evaluate().isNotEmpty) {
      expect(tester.getSize(summary).height, 0, reason: '默认条件不得占位');
    }
    expect(
      find.descendant(of: summary, matching: find.byType(TextButton)),
      findsNothing,
    );
    expect(find.text('全部影片'), findsNothing, reason: '默认值只在面板内显示');
    expect(find.text('已有磁力'), findsNothing, reason: '默认范围不单独占行');
  }
}

void expectOneEditor() {
  final tablet =
      MediaQuery.sizeOf(find.byType(FilterPanel).evaluate().single)
          .shortestSide >=
      600;
  expect(find.byType(BottomSheet), tablet ? findsNothing : findsOneWidget);
  expect(find.byType(Dialog), tablet ? findsOneWidget : findsNothing);
  expect(find.byType(FilterPanel), findsOneWidget);
  expect(find.byType(AppPanelFooter), findsOneWidget);
  expect(find.text('应用'), findsOneWidget, reason: '禁止两套应用操作');
  expect(
    find.descendant(of: find.byType(FilterPanel), matching: find.text('重置')),
    findsOneWidget,
  );
}

void expectVisibleSearch(WidgetTester tester) {
  final field = find.byType(TextField);
  expect(field.hitTestable(), findsOneWidget);
  final viewport = find.descendant(
    of: find.byType(FilterPanel),
    matching: find.byType(SingleChildScrollView),
  );
  final bounds = tester.getRect(viewport.first);
  final search = tester.getRect(field);
  expect(search.top, greaterThanOrEqualTo(bounds.top - 0.5));
  expect(search.bottom, lessThanOrEqualTo(bounds.bottom + 0.5));
}

class _VendorSite extends SupplementSite {
  _VendorSite(this.zone);
  final int zone;

  @override
  Map<String, dynamic> movie([String id = 'sample']) => {
    ...super.movie(id),
    'type': zone,
    if (zone != 3) 'number': 'DEMO-001',
    'series_id': 'sample',
    'series_name': '虚构系列',
    'relative_movies': [],
  };
}

void main() {
  for (final zone in [0, 1, 2, 3]) {
    for (final role in ['制作商', '系列']) {
      testWidgets('DB $zone $role detail opens one scoped works filter', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final f = (await tester.runAsync(
          () => supplement(fixture: _VendorSite(zone)),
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
          location: '/item/javdb:movie:sample',
        );
        await tap(tester, find.byKey(ValueKey('movie-field-$role')));
        final kind = role == '制作商' ? 'maker' : 'series';
        final id = kind == 'maker' ? 'maker' : 'sample';
        final scope = 'javdb:$kind:$id${zone == 3 ? '' : ':$zone'}';
        expect(
          tester
              .widget<MovieCollectionPage>(find.byType(MovieCollectionPage))
              .filter,
          scope,
        );
        expectResultContract(tester, active: false);
        await tap(tester, find.byTooltip('筛选影片'));
        expect(find.byType(FilterPanel), findsOneWidget);
        if (zone == 0 || (zone == 3 && kind == 'maker')) {
          expectOneEditor();
          expect(find.text('含字幕'), findsOneWidget);
          expect(find.text('评分'), findsOneWidget);
          expect(
            find.text('发行日期从旧到新'),
            kind == 'maker' ? findsOneWidget : findsNothing,
          );
          expect(find.text('年月'), findsNothing);
          await tap(tester, find.widgetWithText(ContentTag, '含字幕'));
          await tap(tester, find.widgetWithText(ContentTag, '已有磁力'));
          await tap(tester, find.text('评分'));
          if (kind == 'maker') {
            await tap(tester, find.widgetWithText(ContentTag, '虚构标签'));
            await tap(tester, find.widgetWithText(ContentTag, '虚构标签二'));
          }
          expectOneEditor();
          await tap(tester, find.text('应用'));
          expectResultContract(tester, active: true);
          final query = tester
              .widget<ContentFeed>(find.byType(ContentFeed))
              .query;
          final applied = BrowseFilter.parse(query.filter!);
          expect(applied.flags, unorderedEquals(['m', 'c']));
          expect(applied.entity!.id, id);
          expect(applied.zone, zone);
          expect(applied.sort, BrowseSort.score);
          if (kind == 'maker') {
            expect(applied.tags.keys, unorderedEquals(['42', '43']));
            await tap(tester, find.text('评分'));
            expectOneEditor();
            await tap(
              tester,
              find.descendant(
                of: find.byType(FilterPanel),
                matching: find.text('重置'),
              ),
            );
            await tester.binding.handlePopRoute();
            await settle(tester);
            expect(
              tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
              query.filter,
            );
          }
        } else {
          expect(find.text('应用'), findsNothing);
          expect(find.text('全部影片'), findsOneWidget);
          await tester.binding.handlePopRoute();
          await settle(tester);
          expectResultContract(tester, active: false);
          await tap(tester, find.byTooltip('筛选影片'));
          await tap(tester, find.text('已有磁力'));
          expect(find.byType(FilterPanel), findsNothing);
          expectResultContract(tester, active: true);
          final feed = tester.widget<ContentFeed>(find.byType(ContentFeed));
          expect(feed.query.filter, scope);
          expect(feed.fixedMovieRange, MovieRange.magnet);
          final param = f.site.adapter.calls
              .lastWhere((r) => r.uri.path == '/api/v1/movies/tags')
              .uri
              .queryParameters;
          expect(
            param['filter_by'],
            '$zone:${kind == "maker" ? "m" : "s"}:$id:m::',
          );
          await tap(tester, find.text('已有磁力'));
          expect(find.byType(FilterPanel), findsOneWidget);
          await tap(tester, find.byTooltip('关闭筛选'));
          expectResultContract(tester, active: true);
        }
        final key = zone == 3
            ? 'library.fc2.movieRange'
            : 'library.db.movieRange';
        expect(prefs.getString(key), 'magnet');
        expect(
          prefs.getString(
            zone == 3 ? 'library.db.movieRange' : 'library.fc2.movieRange',
          ),
          isNull,
        );
        await tap(tester, find.text('重置'));
        expectResultContract(tester, active: false);
        expect(prefs.getString(key), 'all');
        if (kind == 'maker' && (zone == 0 || zone == 3)) {
          final reset = BrowseFilter.parse(
            tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter!,
          );
          expect(reset.zone, zone);
          expect(reset.entity!.id, id);
          expect(reset.conditions, isEmpty);
        }
        expect(find.text('$role · 虚构$role'), findsOneWidget);
        await tap(tester, find.byType(BackButton));
        expect(find.byKey(ValueKey('movie-field-$role')), findsOneWidget);
      });
    }
  }

  testWidgets(
    'Bus actor production page has one right filter and one draft range summary',
    (tester) async {
      await mountBusActor(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(ContentFeed)),
      );
      expect(c.read(movieRangeProvider), MovieRange.magnet);
      expectResultContract(tester, active: false);
      await tap(tester, find.byTooltip('筛选影片'));
      expectOneEditor();
      await tap(tester, find.widgetWithText(ContentTag, '全部影片'));
      await tap(tester, find.byTooltip('关闭筛选'));
      expectResultContract(tester, active: false);
      await tap(tester, find.byTooltip('筛选影片'));
      await tap(tester, find.widgetWithText(ContentTag, '全部影片'));
      await tap(tester, find.text('应用'));
      expect(c.read(movieRangeProvider), MovieRange.all);
      expectResultContract(tester, active: true);
      await tap(tester, find.byTooltip('筛选影片'));
      await tap(
        tester,
        find.descendant(
          of: find.byType(FilterPanel),
          matching: find.text('重置'),
        ),
      );
      await tap(tester, find.byTooltip('关闭筛选'));
      expectResultContract(tester, active: true);
      await tap(tester, find.text('重置'));
      expectResultContract(tester, active: false);
    },
  );
  testWidgets(
    'Bus category result: default zero height, one combined active strip, one draft and Apply',
    (tester) async {
      await bus(tester);
      expectResultContract(tester, active: true);
      final before = tester
          .widget<ContentFeed>(find.byType(ContentFeed))
          .query
          .filter;
      await tap(tester, find.byTooltip('筛选影片'));
      expectOneEditor();
      final c = ProviderScope.containerOf(
        tester.element(find.byType(GenreMoviesPage)),
      );
      await tester.runAsync(() => c.read(genreDirectoryProvider('bus').future));
      await settle(tester);
      await tap(tester, find.widgetWithText(ContentTag, '全部影片'));
      await tap(tester, find.widgetWithText(ContentTag, '剧情与旅行'));
      expectOneEditor();
      expect(
        tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
        before,
      );
      await tap(tester, find.byTooltip('关闭筛选'));
      expect(
        tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
        before,
      );
      await tap(tester, find.byTooltip('筛选影片'));
      await tap(tester, find.widgetWithText(ContentTag, '全部影片'));
      await tester.tapAt(
        Offset(8, tester.getTopLeft(find.byType(BottomSheet)).dy / 2),
      );
      await settle(tester);
      expect(find.byType(FilterPanel), findsNothing, reason: '遮罩取消草稿');
      expect(
        tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
        before,
      );
      expect(c.read(movieRangeProvider), MovieRange.magnet);
      await tap(tester, find.byTooltip('筛选影片'));
      await tap(tester, find.widgetWithText(ContentTag, '全部影片'));
      await tap(tester, find.widgetWithText(ContentTag, '剧情与旅行'));
      await tap(tester, find.text('应用'));
      expectResultContract(tester, active: true);
      expect(find.text('全部影片'), findsOneWidget);
      expect(find.text('日常、剧情与旅行'), findsOneWidget);
      expect(c.read(movieRangeProvider), MovieRange.all);
      await tap(tester, find.text('重置').last);
      expectResultContract(tester, active: false);
      expect(c.read(movieRangeProvider), MovieRange.magnet);
      expect(
        tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Bus main: categories edit inline, no nested sheet, cancel and default no strip',
    (tester) async {
      final (:container, :site) = await mountMakerLibrary(tester);
      await tester.runAsync(
        () => container.read(busGenresProvider.notifier).select({'3': '虚构分类'}),
      );
      await settle(tester);
      expectResultContract(tester, active: true);
      await tap(tester, find.byTooltip('筛选影片，已启用1项'));
      await settle(tester);
      expectOneEditor();
      await tap(tester, find.widgetWithText(ContentTag, '虚构分类'));
      expectOneEditor();
      expect(container.read(busGenresProvider).tags, {'3': '虚构分类'});
      await tap(tester, find.byTooltip('关闭筛选'));
      expectResultContract(tester, active: true);
      expect(container.read(busGenresProvider).tags, {'3': '虚构分类'});
      await tap(tester, find.text('重置').last);
      expectResultContract(tester, active: false);
      expect(
        site.calls.where((r) => r.uri.path == '/ajax/addfavorite.php'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'FC2 main has no default strip and applies inline classification only once',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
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
      await tap(tester, find.text('FC2'));
      expectResultContract(tester, active: false);
      await tap(tester, find.byTooltip('筛选FC2'));
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FilterPanel)),
      );
      await tester.runAsync(() => c.read(browseTagsProvider(3).future));
      await settle(tester);
      expectOneEditor();
      await tap(tester, find.widgetWithText(ContentTag, '已有磁力'));
      await tap(tester, find.widgetWithText(ContentTag, '虚构标签'));
      expectOneEditor();
      expect(c.read(browseFilterProvider(3)).conditions, isEmpty);
      await tap(tester, find.text('应用'));
      expectResultContract(tester, active: true);
      expect(find.text('已有磁力'), findsOneWidget);
      expect(find.text('虚构标签'), findsOneWidget);
      await tap(tester, find.text('重置'));
      expectResultContract(tester, active: false);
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
        'DB actor production presentation contract $size dark=$dark font1.3',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await mountActorFilters(tester, dark: dark);
          expectResultContract(tester, active: false);
          await tap(tester, find.byTooltip('筛选影片'));
          expectOneEditor();
          await tap(tester, find.widgetWithText(ContentTag, '含磁链'));
          await tap(tester, find.widgetWithText(ContentTag, '含字幕'));
          await tap(tester, find.widgetWithText(ContentTag, '虚构分类'));
          expect(find.text('187'), findsOneWidget);
          await tap(tester, find.text('应用'));
          expectResultContract(tester, active: true);
          expect(find.text('187'), findsNothing);
          final before = tester
              .widget<ContentFeed>(find.byType(ContentFeed))
              .query
              .filter;
          await tap(tester, find.byTooltip('筛选影片'));
          await tap(tester, find.text('重置').last);
          await tester.binding.handlePopRoute();
          await settle(tester);
          expect(
            tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
            before,
          );
          await tap(tester, find.byTooltip('筛选影片'));
          await tester.showKeyboard(find.byType(TextField));
          tester.view.viewInsets = const FakeViewPadding(bottom: 260);
          await tester.enterText(find.byType(TextField), '另一');
          await tester.pumpAndSettle();
          expectOneEditor();
          expect(find.text('应用').hitTestable(), findsOneWidget);
          expect(find.text('重置').hitTestable(), findsOneWidget);
          expectVisibleSearch(tester);
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await tap(tester, find.byTooltip('关闭筛选'));
          await tap(tester, find.text('重置'));
          expectResultContract(tester, active: false);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final zone in [0, 3]) {
    for (final size in [
      const Size(320, 700),
      const Size(844, 390),
      const Size(800, 1280),
      const Size(1280, 800),
    ]) {
      for (final dark in [false, true]) {
        testWidgets(
          'DB $zone single-strip/one-editor contract $size dark=$dark font1.3',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.platformDispatcher.textScaleFactorTestValue = 1.3;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.view.resetViewInsets);
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            SharedPreferences.setMockInitialValues({
              'theme': dark ? 'dark' : 'light',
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
              location: '/genre/javdb:genre:42:$zone?title=虚构标签',
            );
            final container = ProviderScope.containerOf(
              tester.element(find.byType(GenreMoviesPage)),
            );
            await tester.runAsync(
              () => container.read(browseTagsProvider(zone).future),
            );
            await settle(tester);
            expectResultContract(tester, active: true);
            final initial = tester
                .widget<ContentFeed>(find.byType(ContentFeed))
                .query
                .filter;
            await tap(tester, find.byTooltip('筛选影片'));
            expectOneEditor();
            expect(
              find.byType(TextField),
              findsOneWidget,
              reason: '分类搜索直接在当前面板',
            );
            await tap(tester, find.widgetWithText(ContentTag, '已有磁力'));
            await tap(tester, find.widgetWithText(ContentTag, '含字幕'));
            await tap(tester, find.widgetWithText(ContentTag, '虚构标签二'));
            expectOneEditor();
            expect(
              tester.widget<ContentFeed>(find.byType(ContentFeed)).query.filter,
              initial,
            );
            await tap(tester, find.text('应用'));
            expectResultContract(tester, active: true);
            final query = BrowseFilter.parse(
              tester
                  .widget<ContentFeed>(find.byType(ContentFeed))
                  .query
                  .filter!,
            );
            expect(query.flags, containsAll(['m', 'c']));
            expect(query.tags.keys, ['42', '43']);
            expect(
              container.read(
                zone == 3 ? fc2MovieRangeProvider : dbMovieRangeProvider,
              ),
              MovieRange.magnet,
            );
            // Reset stays a draft until the single Apply; system back abandons it.
            await tap(tester, find.byTooltip('筛选影片'));
            await tap(tester, find.text('重置').last);
            expectOneEditor();
            await tester.binding.handlePopRoute();
            await settle(tester);
            expect(
              BrowseFilter.parse(
                tester
                    .widget<ContentFeed>(find.byType(ContentFeed))
                    .query
                    .filter!,
              ).tags.length,
              2,
            );
            await tap(tester, find.text('重置').last);
            expectResultContract(tester, active: false);
            await tap(tester, find.byTooltip('筛选影片'));
            final field = find.byType(TextField);
            await tester.showKeyboard(field);
            tester.view.viewInsets = const FakeViewPadding(bottom: 260);
            await tester.enterText(field, '不存在');
            await tester.pumpAndSettle();
            expectOneEditor();
            expect(find.text('应用').hitTestable(), findsOneWidget);
            expect(find.text('重置').hitTestable(), findsOneWidget);
            expectVisibleSearch(tester);
            tester.view.resetViewInsets();
            await tester.pumpAndSettle();
            await tap(tester, find.byTooltip('关闭筛选'));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
  testWidgets(
    'weekly discovery production presentation uses one summary and one FilterPanel',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mountWeekly(tester);
      expectWeeklyContract(tester, past: false);
      await tap(tester, find.byType(DiscoveryFilterButton));
      expect(find.byType(FilterPanel), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('应用'), findsOneWidget);
      expect(find.text('影片范围'), findsNothing);
      await tap(tester, find.byTooltip('关闭筛选'));
      expectWeeklyContract(tester, past: false);
    },
  );
}
