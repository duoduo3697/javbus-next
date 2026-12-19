import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'support/filter_ab_prototype.dart';
import 'support/filter_c_prototype.dart' show filterPreviewCases;

Future<void> mount(
  WidgetTester tester,
  FilterLayout layout,
  String scene, {
  Size size = const Size(412, 892),
  String? section,
  bool sample = false,
  double scale = 1,
  bool dark = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(
    FilterABPrototype(
      layout: layout,
      sceneId: scene,
      section: section,
      sample: sample,
      scale: scale,
      dark: dark,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final layout in FilterLayout.values) {
    testWidgets('${layout.name}: short tasks fit content on phone and tablet', (
      tester,
    ) async {
      for (final size in [const Size(412, 892), const Size(1280, 800)]) {
        await mount(tester, layout, 'bus-actor', size: size);
        expect(
          tester.getSize(find.byType(FilterABEditor)).height,
          lessThan(300),
        );
        expect(find.byType(Checkbox), findsNothing);
        expect(find.text('全部影片'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
    testWidgets(
      '${layout.name}: tags retain hidden selections; cancel/reset/apply draft',
      (tester) async {
        await mount(
          tester,
          layout,
          'bus',
          section: '分类',
          size: const Size(1280, 800),
        );
        await tester.tap(find.byKey(const ValueKey('tag-分类-剧情')));
        await tester.enterText(find.byKey(const ValueKey('search-分类')), '新');
        await tester.pumpAndSettle();
        expect(find.text('已选'), findsOneWidget);
        expect(find.text('剧情'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('tag-分类-新人')));
        await tester.pumpAndSettle();
        final tags = tester
            .widgetList<ContentTag>(find.byType(ContentTag))
            .where((w) => w.selected == true)
            .map((w) => w.label);
        expect(tags, containsAll(['剧情', '新人']));
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();
        expect(find.byType(FilterABEditor), findsNothing);
        expect(find.text('剧情 · 新人'), findsOneWidget);
        await tester.tap(find.byTooltip('打开筛选'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(FilterABEditor),
            matching: find.text('重置'),
          ),
        );
        await tester.tap(find.byTooltip('关闭筛选'));
        await tester.pumpAndSettle();
        expect(
          find.text('剧情 · 新人'),
          findsOneWidget,
          reason: 'Reset remains draft until applied.',
        );
        await tester.tap(find.byTooltip('打开筛选'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(FilterABEditor),
            matching: find.text('重置'),
          ),
        );
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byType(FilterSummary)).height, 0);
      },
    );
  }
  testWidgets('B expands options in place without nested route', (
    tester,
  ) async {
    await mount(tester, FilterLayout.b, 'fc2');
    expect(find.byKey(const ValueKey('search-分类')), findsNothing);
    await tester.tap(find.text('分类'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-分类')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('search-分类')), '新');
    await tester.pumpAndSettle();
    await tester.tap(find.text('排序'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-分类')), findsNothing);
    expect(find.byType(FilterABEditor), findsOneWidget);
    await tester.tap(find.text('分类'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('search-分类')))
          .controller!
          .text,
      '新',
    );
  });
  testWidgets('Both layouts render every case and responsive edge states', (
    tester,
  ) async {
    for (final layout in FilterLayout.values) {
      for (final size in [const Size(412, 892), const Size(1280, 800)]) {
        for (final scene in filterPreviewCases) {
          await mount(tester, layout, scene.id, size: size);
          expect(
            tester.takeException(),
            isNull,
            reason: '${layout.name} ${scene.id} $size',
          );
        }
      }
      for (final size in [const Size(800, 412), const Size(800, 1280)]) {
        for (final section in ['分类', '年月']) {
          await mount(
            tester,
            layout,
            'fc2',
            size: size,
            section: section,
            scale: 1.3,
            dark: true,
            sample: true,
          );
          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '${layout.name} $section keyboard $size',
          );
          expect(find.text('应用'), findsOneWidget);
          tester.view.resetViewInsets();
        }
      }
    }
  });
}
