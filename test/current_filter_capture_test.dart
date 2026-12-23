import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/widgets/filter_panel.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/features/library/library_filter_sheet.dart';
import 'package:jnext/features/javdb/browse_page.dart';
import 'package:jnext/features/search/search_page.dart';

import 'support/current_filter_capture.dart';
import 'support/filter_c_prototype.dart' show filterPreviewCases;

Future<void> mountCurrent(
  WidgetTester tester,
  String id, {
  Size size = const Size(412, 892),
  bool sample = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    CurrentFilterCapture(id: id, prefs: prefs, sample: sample),
  );
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  final dynamic state = tester.state(find.byType(CurrentHost));
  await state.open();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  for (final id in ['bus', 'fc2', 'db-maker', 'fc2-maker']) {
    testWidgets(
      'Tablet keyboard keeps the complete $id field and actions in view',
      (tester) async {
        addTearDown(tester.view.resetViewInsets);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await mountCurrent(tester, id, size: const Size(1280, 800));
        expect(find.byType(Dialog), findsOneWidget);
        final fields = find.byType(TextField);
        if (id.endsWith('-maker')) {
          expect(fields, findsOneWidget);
          expect(find.text('评分'), findsOneWidget);
          expect(find.text('发行日期从旧到新'), findsOneWidget);
          expect(find.text('含字幕'), findsOneWidget);
        }
        for (final field in [
          for (var i = 0; i < fields.evaluate().length; i++) fields.at(i),
        ]) {
          await tester.ensureVisible(field);
          await tester.pumpAndSettle();
          await tester.showKeyboard(field);
          for (final inset in [160.0, 330.0, 406.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: inset);
            await tester.pumpAndSettle();
            final scroll = find.descendant(
              of: find.byType(FilterPanel),
              matching: find.byType(SingleChildScrollView),
            );
            final rect = tester.getRect(field);
            final viewport = tester.getRect(scroll);
            expect(rect.top, greaterThanOrEqualTo(viewport.top - 1));
            expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + 1));
            expect(field.hitTestable(), findsOneWidget);
            expect(
              tester.getRect(find.text('应用')).bottom,
              lessThanOrEqualTo(800 - inset),
            );
            expect(find.text('重置').hitTestable(), findsOneWidget);
          }
          await tester.enterText(field, '甲');
          await tester.pumpAndSettle();
          expect(field.hitTestable(), findsOneWidget);
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(FilterPanel), findsNothing);
      },
    );
  }
  testWidgets(
    'FC2 grouped shortcuts retain the pinned reset and locate the category search',
    (tester) async {
      await mountCurrent(tester, 'fc2', size: const Size(360, 720));
      for (final label in [
        '已有磁力',
        '含字幕',
        '剧情',
        '新人',
        '单体作品',
        '其他',
        '分类甲',
        '分类乙',
        '分类丙',
      ]) {
        final option = find.widgetWithText(ContentTag, label);
        await tester.ensureVisible(option);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      final summary = find.byType(FilterSummary);
      expect(find.text('已有磁力 · 含字幕'), findsOneWidget);
      final reset = tester.getRect(find.text('重置'));
      await tester.drag(find.text('已有磁力 · 含字幕'), const Offset(-340, 0));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('重置')), reset);
      expect(tester.getSize(summary).height, lessThanOrEqualTo(56));
      final genres = find.textContaining('剧情、新人');
      await tester.tapAt(
        tester.getRect(genres).intersect(tester.getRect(summary)).center,
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('关闭筛选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(find.text('重置'), findsNothing);
      expect(find.textContaining('剧情、新人'), findsNothing);
    },
  );

  testWidgets(
    'Current captures invoke production panels rather than proposal editors',
    (tester) async {
      await mountCurrent(tester, 'bus');
      expect(find.byType(LibraryFilterButton), findsOneWidget);
      expect(find.byType(FilterPanel), findsOneWidget);
      await mountCurrent(tester, 'fc2');
      expect(find.byType(BrowseFilterButton), findsOneWidget);
      expect(find.byType(FilterPanel), findsOneWidget);
      expect(find.byType(ContentTag), findsWidgets);
      await mountCurrent(tester, 'search-type');
      expect(find.byType(SearchPage), findsOneWidget);
      expect(find.byType(FilterPanel), findsOneWidget);
      expect(find.text('应用'), findsOneWidget);
    },
  );
  testWidgets(
    'Vendor ranges open a short immediate panel, actor keeps its draft panel',
    (tester) async {
      for (final id in ['bus-works', 'db-legacy']) {
        await mountCurrent(tester, id);
        expect(find.byType(FilterPanel), findsOneWidget);
        expect(find.text('全部影片'), findsOneWidget);
        expect(find.text('已有磁力'), findsOneWidget);
        expect(find.text('应用'), findsNothing);
        expect(tester.getSize(find.byType(FilterPanel)).height, lessThan(260));
      }
      await mountCurrent(tester, 'bus-actor');
      expect(find.byType(FilterPanel), findsOneWidget);
      expect(tester.getSize(find.byType(FilterPanel)).height, lessThan(260));
    },
  );
  testWidgets(
    'Current production capture inventory opens each entry on phone and tablet',
    (tester) async {
      for (final size in [const Size(412, 892), const Size(1280, 800)]) {
        for (final scene in filterPreviewCases) {
          debugPrint('Inventory ${scene.id} $size');
          await mountCurrent(tester, scene.id, size: size);
          expect(tester.takeException(), isNull, reason: '${scene.id} $size');
          if (scene.id == 'reader') expect(find.text('看楼主'), findsOneWidget);
          if (scene.id == 'resources') {
            expect(find.text('高清'), findsWidgets);
            expect(find.text('字幕'), findsWidgets);
          }
          if (scene.id == 'search-source') {
            expect(find.byType(FilterPanel), findsNothing);
          }
          if ((scene.id.startsWith('search-') && scene.id != 'search-source') ||
              scene.id.startsWith('local-') ||
              scene.id == 'bus-works' ||
              scene.id == 'db-legacy') {
            expect(find.byType(FilterPanel), findsOneWidget, reason: scene.id);
          }
        }
      }
    },
  );
}
