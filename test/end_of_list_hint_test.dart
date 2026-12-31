import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/pull_refresh.dart';

void main() {
  for (final physics in [
    const ClampingScrollPhysics(),
    const BouncingScrollPhysics(),
  ]) {
    testWidgets(
      'only held overscroll shows the terminal message with $physics',
      (t) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        Future<void> mount(String? message) async {
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: EndOfListHint(
                  message: message,
                  child: ListView(
                    controller: controller,
                    physics: physics,
                    children: const [SizedBox(height: 1400), Text('最后一条')],
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
        }

        await mount('已显示全部');
        final hint = find.text('已显示全部');
        controller.jumpTo(controller.position.maxScrollExtent);
        await t.pumpAndSettle();
        expect(hint, findsNothing);
        final bottom = controller.position.maxScrollExtent;
        Future<TestGesture> pull() async {
          final g = await t.startGesture(t.getCenter(find.byType(ListView)));
          await g.moveBy(const Offset(0, -50));
          await g.moveBy(const Offset(0, -30));
          await t.pump();
          return g;
        }

        final g = await pull();
        expect(hint, findsOneWidget);
        await t.pump(const Duration(seconds: 2));
        expect(hint, findsOneWidget);
        await g.up();
        await t.pump();
        expect(hint, findsNothing);
        await t.pumpAndSettle();
        expect(controller.position.maxScrollExtent, bottom);
        final cancel = await pull();
        expect(hint, findsOneWidget);
        await cancel.cancel();
        await t.pumpAndSettle();
        expect(hint, findsNothing);
        await mount(null);
        final more = await pull();
        expect(hint, findsNothing);
        await more.up();
        await t.pumpAndSettle();
      },
    );
  }
}
