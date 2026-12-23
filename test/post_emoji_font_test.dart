import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Noto Emoji uses a format-12 Unicode cmap. Check the shipped font itself so
// a host system's fallback font cannot hide a missing bundled glyph.
bool containsGlyph(ByteData font, int codePoint) {
  for (var table = 0; table < font.getUint16(4); table++) {
    final entry = 12 + table * 16;
    if (font.getUint32(entry) != 0x636d6170) continue; // cmap
    final cmap = font.getUint32(entry + 8);
    for (var encoding = 0; encoding < font.getUint16(cmap + 2); encoding++) {
      final subtable = cmap + font.getUint32(cmap + 8 + encoding * 8);
      if (font.getUint16(subtable) != 12) continue;
      for (var group = 0; group < font.getUint32(subtable + 12); group++) {
        final range = subtable + 16 + group * 12;
        final first = font.getUint32(range);
        if (codePoint >= first && codePoint <= font.getUint32(range + 4)) {
          return font.getUint32(range + 8) + codePoint - first != 0;
        }
      }
    }
  }
  return false;
}

void main() {
  testWidgets('bundled emoji font renders the shrine glyph', (tester) async {
    final bytes = await rootBundle.load('assets/fonts/NotoEmoji.ttf');
    expect(containsGlyph(bytes, 0x26e9), isTrue);
    expect(containsGlyph(bytes, 0x10ffff), isFalse);
    final font = FontLoader('JNextEmoji')..addFont(Future.value(bytes));
    await font.load();

    Future<Uint8List> render(String text) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: const ValueKey('emoji'),
              child: SizedBox(
                width: 56,
                height: 56,
                child: ColoredBox(
                  color: Colors.white,
                  child: Center(
                    child: Text(
                      text,
                      style: const TextStyle(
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
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('emoji')),
      );
      final image = (await tester.runAsync(() => boundary.toImage()))!;
      try {
        final pixels = (await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
        return pixels.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    }

    // Compare in the same renderer: macOS and Linux rasterize real fonts
    // differently, but a visible shrine must be neither blank nor a tofu box.
    final blank = await render(' ');
    final missing = await render('\u{10ffff}');
    for (final text in ['⛩', '⛩️']) {
      final shrine = await render(text);
      expect(shrine, isNot(orderedEquals(blank)));
      expect(shrine, isNot(orderedEquals(missing)));
    }
  });
}
