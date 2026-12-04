import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_signature.dart';

void main() {
  testWidgets('long signatures contain only content and remain fully visible', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: FTheme(
          data: AppTheme.light,
          child: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  const SizedBox(height: 100),
                  ForumSignature(
                    children: const [
                      SizedBox(height: 500, child: Text('长签名内容')),
                    ],
                  ),
                  const SizedBox(height: 1000),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final signature = find.byType(ForumSignature);
    expect(find.text('个性签名'), findsNothing);
    expect(tester.getSize(signature).height, greaterThan(500));
    expect(find.text('展开签名'), findsNothing);
    expect(find.text('收起签名'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('short signatures do not offer an unnecessary expansion', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FTheme(
          data: AppTheme.dark,
          child: const Scaffold(body: ForumSignature(children: [Text('简短签名')])),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('简短签名'), findsOneWidget);
    expect(find.text('展开签名'), findsNothing);
    expect(tester.getSize(find.byType(ForumSignature)).height, lessThan(96));
    expect(tester.takeException(), isNull);
  });
}
