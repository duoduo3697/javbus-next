import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'support/filter_a_summary_prototype.dart';
import 'support/filter_ab_prototype.dart' show FilterABEditor;

Future<SummaryPreviewCatalog> mount(
  WidgetTester tester,
  SummaryScenario scenario, {
  Size size = const Size(412, 892),
  bool dark = false,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final repo = SummaryPreviewCatalog(includeCovers: false);
  await tester.pumpWidget(
    SummaryPrototype(
      preferences: preferences,
      scenario: scenario,
      catalog: repo,
      dark: dark,
      scale: scale,
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

double summaryHeight(WidgetTester tester) =>
    find.byType(FilterSummary).evaluate().isEmpty
    ? 0
    : tester.getSize(find.byType(FilterSummary)).height;

String get genres => summaryInitial(SummaryScenario.many)['分类']!.join('、');
void main() {
  testWidgets(
    'Default is zero-height; few/many keep one production summary and fixed reset',
    (tester) async {
      for (final size in [const Size(412, 892), const Size(1280, 800)]) {
        await mount(tester, SummaryScenario.defaults, size: size);
        expect(summaryHeight(tester), 0);
        expect(find.text('重置'), findsNothing);
        expect(find.byType(MovieRangeSelect), findsNothing);
        expect(find.byType(MovieCard), findsWidgets);
        final firstCardTop = tester.getTopLeft(find.byType(MovieCard).first).dy;
        expect(
          firstCardTop - tester.getRect(find.byType(AppBar)).bottom,
          lessThan(24),
        );
        for (final scenario in [SummaryScenario.few, SummaryScenario.many]) {
          await mount(tester, scenario, size: size);
          expect(find.byType(FilterSummary), findsOneWidget);
          expect(
            tester.getTopLeft(find.byType(MovieCard).first).dy,
            closeTo(firstCardTop + summaryHeight(tester), .1),
          );
          expect(summaryHeight(tester), lessThanOrEqualTo(56));
          expect(find.text('重置'), findsOneWidget);
          expect(find.byType(MovieRangeSelect), findsNothing);
          final reset = tester.getRect(find.text('重置'));
          expect(reset.right, lessThan(size.width));
          expect(reset.left, greaterThan(size.width - 110));
          for (final text in tester.widgetList<Text>(
            find.descendant(
              of: find.byType(FilterSummary),
              matching: find.byType(Text),
            ),
          )) {
            if (text.data != '重置') expect(text.maxLines, 1);
          }
        }
      }
    },
  );
  testWidgets(
    'Phone many-condition summary scrolls independently while reset remains fixed',
    (tester) async {
      await mount(tester, SummaryScenario.many);
      final before = tester.getRect(find.text('重置'));
      final firstX = tester.getTopLeft(find.text('已有磁力 · 含字幕')).dx;
      final scroll = find.descendant(
        of: find.byType(FilterSummary),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(scroll, const Offset(-250, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('已有磁力 · 含字幕')).dx, lessThan(firstX));
      expect(tester.getRect(find.text('重置')), before);
    },
  );
  testWidgets(
    'Condition opens same A panel at categories; cancel and panel reset preserve applied draft',
    (tester) async {
      await mount(tester, SummaryScenario.many);
      await tester.ensureVisible(find.text(genres));
      await tester.tap(find.text(genres));
      await tester.pumpAndSettle();
      expect(find.byType(FilterABEditor), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      final search = find.byKey(const ValueKey('search-分类'));
      expect(search, findsOneWidget);
      expect(
        tester.getRect(search).bottom,
        lessThan(tester.getRect(find.text('应用')).top),
      );
      expect(
        tester
            .widget<ContentTag>(find.byKey(const ValueKey('tag-分类-剧情')))
            .selected,
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('tag-分类-剧情')));
      await tester.tap(find.byTooltip('关闭筛选'));
      await tester.pumpAndSettle();
      expect(find.text(genres), findsOneWidget);
      await tester.tap(find.byTooltip('筛选影片'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(FilterABEditor),
          matching: find.text('重置'),
        ),
      );
      await tester.tap(find.byTooltip('关闭筛选'));
      await tester.pumpAndSettle();
      expect(find.text(genres), findsOneWidget);
    },
  );
  testWidgets(
    'List reset refreshes immediately; panel reset only applies on Apply',
    (tester) async {
      final repo = await mount(tester, SummaryScenario.few);
      final old = repo.requests;
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(summaryHeight(tester), 0);
      expect(repo.requests, greaterThan(old));
      await mount(tester, SummaryScenario.many);
      await tester.tap(find.byTooltip('筛选影片'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(FilterABEditor),
          matching: find.text('重置'),
        ),
      );
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(summaryHeight(tester), 0);
    },
  );
  testWidgets(
    'Landscape, tablet portrait, large dark text and keyboard keep summary single-line',
    (tester) async {
      for (final size in [const Size(800, 412), const Size(800, 1280)]) {
        await mount(
          tester,
          SummaryScenario.many,
          size: size,
          dark: true,
          scale: 1.3,
        );
        expect(summaryHeight(tester), lessThanOrEqualTo(56));
        await tester.tap(find.byTooltip('筛选影片'));
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('应用'), findsOneWidget);
        tester.view.resetViewInsets();
      }
    },
  );
}
