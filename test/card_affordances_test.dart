import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('selected border survives immersive fade dark=$dark', (
      tester,
    ) async {
      final theme = dark ? AppTheme.dark : AppTheme.light;
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.material(theme),
          home: FTheme(
            data: theme,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                  key: const ValueKey('pixels'),
                  child: SizedBox(
                    width: 160,
                    child: MovieCard(
                      id: 'fixture',
                      content: const MovieCardContent(title: '完整片名', rank: 2),
                      poster: const ColoredBox(color: Colors.blue),
                      selected: true,
                      onTap: () => taps++,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(CardSelectionMark)),
        const Size.square(22),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('pixels')),
      );
      final image = (await tester.runAsync(() => boundary.toImage()))!;
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      // Straight bottom edge is inside the fade's opaque end. The selected
      // outline must remain the theme primary instead of fading away.
      final offset = (199 * image.width + 80) * 4;
      final pixel = Color.fromARGB(
        bytes.getUint8(offset + 3),
        bytes.getUint8(offset),
        bytes.getUint8(offset + 1),
        bytes.getUint8(offset + 2),
      );
      expect(pixel, theme.colors.primary);
      image.dispose();
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp('第 2 名.*完整片名')), findsOneWidget);
      semantics.dispose();
      await tester.tap(find.byType(MovieCard));
      expect(taps, 1);
    });
  }

  testWidgets(
    'metadata action keeps a transparent 48dp target outside poster',
    (tester) async {
      var opened = 0, tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: FTheme(
            data: AppTheme.light,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 160,
                  child: MovieCard(
                    id: 'film',
                    content: const MovieCardContent(
                      title: '影片',
                      hasAction: true,
                    ),
                    poster: const ColoredBox(color: Colors.blue),
                    onTap: () => tapped++,
                    metadataAction: CardActionButton(
                      label: '影片操作',
                      onPressed: () => opened++,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byType(CardActionButton);
      expect(tester.getSize(button), const Size.square(48));
      expect(tester.getTopLeft(button).dy, 206);
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: button, matching: find.byType(Icon)),
            )
            .size,
        18,
      );
      await tester.tap(button);
      expect(opened, 1);
      expect(tapped, 0);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(find.bySemanticsLabel('影片操作'), findsOneWidget);
      semantics.dispose();
    },
  );
}
