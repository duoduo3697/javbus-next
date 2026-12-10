import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/catalog_image.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'taxonomy_flow_test.dart' show adapter, launch;

void main() {
  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets(
        'actor profile stays compact and keeps every site field at $size scale=$scale',
        (tester) async {
          final transport = adapter();
          await launch(tester, transport, scale: scale);
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          await tester.tap(find.text('演员'));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(ItemCard).first);
          await tester.pumpAndSettle();
          expect(find.text('演员资料'), findsOneWidget);
          expect(
            tester.getSize(find.byKey(const ValueKey('actor-portrait'))),
            const Size(80, 80),
          );
          final portrait = find.descendant(
            of: find.byKey(const ValueKey('actor-portrait')),
            matching: find.byType(CatalogImage),
          );
          expect(tester.widget<CatalogImage>(portrait).maxDecodeWidth, 256);
          expect(
            tester.widget<CatalogImage>(portrait).borderRadius,
            BorderRadius.circular(12),
          );
          for (final field in [
            '生日',
            '2000-01-02',
            '年龄',
            '26',
            '身高',
            '165cm',
            '爱好',
            '绘画：水彩',
          ]) {
            expect(find.text(field), findsOneWidget);
          }
          if (find
              .byKey(const ValueKey('actor-works-heading'))
              .evaluate()
              .isEmpty) {
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('actor-works-heading')),
              100,
            );
          }
          final profile = tester.getRect(
            find.byKey(const ValueKey('actor-profile')),
          );
          final heading = tester.getRect(
            find.byKey(const ValueKey('actor-works-heading')),
          );
          final range = tester.getRect(find.byType(MovieRangeSelect));
          expect(heading.center.dy, closeTo(range.center.dy, 1));
          expect(heading.right, lessThanOrEqualTo(range.left));
          await tester.ensureVisible(find.byType(MovieRangeSelect));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('影片资源范围'));
          await tester.pumpAndSettle();
          expect(find.text('已有磁力'), findsOneWidget);
          await tester.tap(find.text('全部影片').last);
          await tester.pumpAndSettle();
          final wide = size.width >= 840 * scale;
          if (wide) {
            expect(profile.right, lessThan(heading.left));
            expect(heading.top, lessThan(profile.bottom));
          } else {
            expect(heading.top, greaterThanOrEqualTo(profile.bottom));
          }
          if (scale == 1 && size.height >= 800) {
            expect(
              tester.getTopLeft(find.byType(ItemCard).first).dy,
              lessThan(size.height - 120),
            );
          }
          final c = ProviderScope.containerOf(
            tester.element(find.byType(ActressDetail)),
          );
          for (final mode in [ThemeMode.dark, ThemeMode.light]) {
            await c.read(themeProvider.notifier).select(mode);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }

  testWidgets(
    'actor works keep pagination and scroll data when the profile changes sides on rotation',
    (tester) async {
      final transport = adapter();
      await launch(tester, transport);
      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ItemCard).first);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      expect(find.text('新作品'), findsOneWidget);
      final calls = transport.calls.length;
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(find.text('新作品'), findsOneWidget);
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('新作品'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('新作品'), findsOneWidget);
      expect(transport.calls.length, calls);
      expect(
        transport.calls.where((r) => r.uri.path == '/star/alpha'),
        hasLength(1),
      );
      expect(
        transport.calls.where((r) => r.uri.path == '/star/alpha/7'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
