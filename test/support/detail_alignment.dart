import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void expectDetailBaseline(WidgetTester tester, String label, String value) {
  double firstBaseline(String text) {
    final box = tester.renderObject<RenderBox>(find.text(text));
    final offset = box.getDryBaseline(
      box.constraints,
      TextBaseline.alphabetic,
    )!;
    return box.localToGlobal(Offset(0, offset)).dy;
  }

  expect(
    firstBaseline(value),
    closeTo(firstBaseline(label), .01),
    reason: label,
  );
}
