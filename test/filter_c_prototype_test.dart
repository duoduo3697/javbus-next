import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'support/filter_c_prototype.dart';

const output = String.fromEnvironment('JNEXT_FILTER_PREVIEW_OUTPUT');

Future<void> mountPreview(
  WidgetTester tester,
  String id, {
  String? section,
  Size size = const Size(412, 892),
  bool dark = false,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('preview-capture'),
      child: FilterCPrototype(
        initialCase: id,
        initialSection: section,
        dark: dark,
        textScale: scale,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (output.isEmpty) return;
    final file = File('$output/cases.json');
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode([
        for (final scene in filterPreviewCases)
          {
            'id': scene.id,
            'title': scene.title,
            'inline': scene.inline,
            'immediate': scene.immediate,
            'sections': [for (final section in scene.sections) section.label],
          },
      ]),
    );
  });

  testWidgets(
    'C preview keeps one draft, cancel, reset and apply; production summary reused',
    (tester) async {
      await mountPreview(tester, 'bus');
      await tester.tap(find.text('已有磁力'));
      await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('剧情'));
      await tester.tap(find.text('资源'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        '已有磁力',
      );
      await tester.tap(find.byTooltip('关闭筛选'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(FilterSummary)).height, 0);
      await tester.tap(find.byTooltip('打开筛选'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        '全部影片',
      );
      await tester.tap(find.text('已有磁力'));
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.byType(FilterCEditor), findsNothing);
      expect(find.text('已有磁力'), findsOneWidget);
      await tester.tap(find.byTooltip('打开筛选'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(FilterCEditor),
          matching: find.text('重置'),
        ),
      );
      await tester.tap(find.byTooltip('关闭筛选'));
      await tester.pumpAndSettle();
      expect(
        find.text('已有磁力'),
        findsOneWidget,
        reason: 'Reset only changes the draft until Apply.',
      );
    },
  );

  testWidgets(
    'C preview classification search keeps hidden selections and maker exclusivity',
    (tester) async {
      await mountPreview(
        tester,
        'bus',
        section: '分类',
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('剧情'));
      await tester.enterText(find.byKey(const ValueKey('filter-search')), '新');
      await tester.pumpAndSettle();
      expect(find.text('已选'), findsOneWidget);
      expect(find.text('剧情'), findsOneWidget);
      await tester.tap(find.text('新人'));
      await tester.tap(find.text('制作商'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('制作商甲'));
      await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .every((c) => c.value == false),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('C preview discovery capabilities change with its draft kind', (
    tester,
  ) async {
    await mountPreview(tester, 'discovery-movies', size: const Size(1280, 800));
    await tester.tap(find.text('播放排行'));
    await tester.pumpAndSettle();
    expect(find.text('范围'), findsNothing);
    expect(find.text('周期'), findsOneWidget);
    await tester.tap(find.text('Top 250'));
    await tester.pumpAndSettle();
    expect(find.text('周期'), findsNothing);
    await tester.tap(find.text('范围'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按年份'));
    await tester.pumpAndSettle();
    expect(find.text('年份'), findsOneWidget);
    expect(find.text('应用'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'C preview short menus use compact width and immediate selection',
    (tester) async {
      await mountPreview(tester, 'local-expanded', size: const Size(1280, 800));
      expect(
        tester.getSize(find.byType(FilterCEditor)).width,
        lessThanOrEqualTo(400),
      );
      expect(tester.getSize(find.byType(FilterCEditor)).height, lessThan(300));
      expect(find.text('应用'), findsNothing);
      await tester.tap(find.text('FC2'));
      await tester.pumpAndSettle();
      expect(find.byType(FilterCEditor), findsNothing);
      expect(find.text('FC2'), findsOneWidget);
    },
  );

  testWidgets(
    'C preview all source variants render at phone and tablet sizes',
    (tester) async {
      for (final size in [const Size(412, 892), const Size(1280, 800)]) {
        final device = size.width < 600 ? 'phone' : 'tablet';
        for (final scene in filterPreviewCases) {
          final sections = scene.inline
              ? [scene.sections.first]
              : scene.sections;
          for (final section in sections) {
            await mountPreview(
              tester,
              scene.id,
              section: section.label,
              size: size,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$device ${scene.id}/${section.label}',
            );
          }
        }
      }
    },
  );

  testWidgets(
    'C preview portrait, landscape, font scale and keyboard remain usable',
    (tester) async {
      for (final size in [
        const Size(320, 700),
        const Size(892, 412),
        const Size(800, 1280),
        const Size(1280, 800),
      ]) {
        for (final dark in [false, true]) {
          await mountPreview(
            tester,
            'fc2',
            section: '分类',
            size: size,
            dark: dark,
            scale: 1.3,
          );
          expect(tester.takeException(), isNull, reason: '$size/$dark');
        }
      }
      await mountPreview(tester, 'bus', section: '分类');
      await tester.tap(find.text('剧情'));
      await tester.enterText(find.byKey(const ValueKey('filter-search')), '新');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('应用')).bottom, lessThan(592));
      expect(find.text('已选'), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
    },
  );
}
