import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('bundled emoji font renders the shrine glyph', (tester) async {
    final font = FontLoader('JNextEmoji')
      ..addFont(rootBundle.load('assets/fonts/NotoEmoji.ttf'));
    await font.load();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: ValueKey('emoji'),
            child: SizedBox(
              width: 56,
              height: 56,
              child: ColoredBox(
                color: Colors.white,
                child: Center(
                  child: Text(
                    '⛩️',
                    style: TextStyle(
                      fontFamily: 'JNextEmoji',
                      fontSize: 32,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('emoji')),
      matchesGoldenFile('goldens/post_shrine_emoji.png'),
    );
  });
}
