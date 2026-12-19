import 'package:forui/forui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/javdb/discovery_filter.dart';
import 'package:jnext/features/javdb/discovery_page.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/weekly_recommendations_feed.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/filter_panel.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'discovery_ui_test.dart' show tap;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, OrdinaryCatalog;
import 'support.dart';
import 'weekly_recommendations_test.dart';

Future<WeeklySite> mountWeekly(
  WidgetTester tester, {
  int period = -1,
  bool dark = false,
  WeeklySite? site,
}) async {
  SharedPreferences.setMockInitialValues({
    'discovery.filter': DiscoveryFilter.recommendations(period: period).key,
    'theme': dark ? 'dark' : 'light',
  });
  final prefs = await SharedPreferences.getInstance();
  final fixture = site ?? WeeklySite();
  final f = (await tester.runAsync(() => supplement(fixture: fixture)))!;
  final repo = SupplementCatalog(OrdinaryCatalog(), f.session, MemoryStore());
  addTearDown(repo.dispose);
  await mount(
    tester,
    session: f.session,
    catalog: repo,
    prefs: prefs,
    store: MemoryStore(),
  );
  await tap(tester, find.text('发现'));
  return fixture;
}

void expectWeeklyContract(WidgetTester tester, {required bool past}) {
  final feed = find.byType(WeeklyRecommendationsFeed);
  expect(feed, findsOneWidget);
  expect(
    find.descendant(of: feed, matching: find.byType(FilterSummary)),
    findsOneWidget,
  );
  expect(find.byType(MovieRangeSelect), findsNothing);
  final summary = tester.widget<FilterSummary>(find.byType(FilterSummary));
  expect(summary.conditions, hasLength(1));
  expect(summary.showReset, past);
  expect(
    tester.getSize(find.byType(FilterSummary)).height,
    lessThanOrEqualTo(56),
  );
  expect(find.text('重置'), past ? findsOneWidget : findsNothing);
  expect(tester.widget<ItemGrid>(find.byType(ItemGrid)).showRank, false);
}

void main() {
  testWidgets(
    'weekly drafts cancel/reset without fetching another issue; Apply and list reset are distinct',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final site = await mountWeekly(tester, period: 50);
      expectWeeklyContract(tester, past: true);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DiscoveryFeed)),
      );
      int reads() => site.adapter.calls
          .where((c) => c.uri.path == '/api/v1/movies/recommend')
          .length;
      final before = reads();
      await tap(tester, find.byTooltip('筛选发现'));
      expect(find.byType(FilterPanel), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.widgetWithText(ContentTag, '日榜'), findsNothing);
      expect(find.widgetWithText(ContentTag, '已有磁力'), findsNothing);
      await tap(tester, find.widgetWithText(ContentTag, '12月15日'));
      await tap(
        tester,
        find.descendant(
          of: find.byType(FilterPanel),
          matching: find.text('重置'),
        ),
      );
      await tap(tester, find.byTooltip('关闭筛选'));
      expect(container.read(discoveryFilterProvider).recommendationPeriod, 50);
      expect(reads(), before);
      await tap(tester, find.byTooltip('筛选发现'));
      await tap(tester, find.widgetWithText(ContentTag, '12月15日'));
      await tap(tester, find.text('应用'));
      expect(container.read(discoveryFilterProvider).recommendationPeriod, 49);
      expectWeeklyContract(tester, past: true);
      expect(reads(), before + 1);
      await tap(tester, find.text('重置'));
      expect(
        container.read(discoveryFilterProvider).kind,
        DiscoveryKind.recommendations,
      );
      expect(container.read(discoveryFilterProvider).recommendationPeriod, -1);
      expectWeeklyContract(tester, past: false);
      expect(tester.takeException(), null);
    },
  );

  testWidgets(
    'period failure retries in place and older pages append without nested panels',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final site = await mountWeekly(
        tester,
        site: WeeklySite()..failPeriods = true,
      );
      await tap(tester, find.byTooltip('筛选发现'));
      expect(find.text('期次加载失败，重试'), findsOneWidget);
      site.failPeriods = false;
      await tap(tester, find.text('期次加载失败，重试'));
      expect(
        find.descendant(
          of: find.byType(FilterChoices<int>),
          matching: find.byType(ContentTag),
        ),
        findsNWidgets(3),
      );
      await tap(tester, find.text('加载更早期次'));
      expect(
        find.descendant(
          of: find.byType(FilterChoices<int>),
          matching: find.byType(ContentTag),
        ),
        findsNWidgets(5),
      );
      expect(find.text('加载更早期次'), findsNothing);
      expect(find.byType(FilterPanel), findsOneWidget);
      expect(find.text('应用'), findsOneWidget);
      expect(tester.takeException(), null);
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
        'weekly production cards and single editor $size dark=$dark font1.3',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await mountWeekly(tester, dark: dark);
          expectWeeklyContract(tester, past: false);
          await tap(tester, find.byTooltip('筛选发现'));
          expect(find.byType(FilterPanel), findsOneWidget);
          expect(
            find.byType(size.shortestSide >= 600 ? Dialog : BottomSheet),
            findsOneWidget,
          );
          expect(find.text('期次'), findsOneWidget);
          expect(find.text('影片范围'), findsNothing);
          expect(find.text('榜单周期'), findsNothing);
          expect(find.text('应用'), findsOneWidget);
          expect(find.text('重置'), findsOneWidget);
          final apply = tester.getRect(find.widgetWithText(FButton, '应用'));
          expect(apply.bottom, lessThanOrEqualTo(size.height));
          await tap(tester, find.text('加载更早期次'));
          await tap(tester, find.byTooltip('关闭筛选'));
          expectWeeklyContract(tester, past: false);
          expect(tester.takeException(), null);
        },
      );
    }
  }
}
