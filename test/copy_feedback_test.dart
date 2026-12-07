import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/widgets/copy_feedback.dart';

void main() {
  testWidgets(
    'copy feedback stays compact above an open panel and repeated copies replace it',
    (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.material(AppTheme.dark),
          home: FTheme(
            data: AppTheme.dark,
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (context) => TextButton(
                      onPressed: () => copyText(context, 'panel text'),
                      child: const Text('复制面板内容'),
                    ),
                  ),
                  child: const Text('打开面板'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开面板'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('复制面板内容'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('copy-feedback')), findsOneWidget);
        final notice = tester.widget<Material>(
          find.byKey(const ValueKey('copy-feedback')),
        );
        expect(notice.color, AppTheme.dark.colors.card);
        expect(
          tester.getSize(find.byKey(const ValueKey('copy-feedback'))).width,
          lessThan(160),
        );
        expect(find.byType(BottomSheet), findsOneWidget);
      }
      expect(copied, ['panel text', 'panel text']);
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(find.text('已复制'), findsNothing);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('clipboard failure never shows copied success', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'unavailable');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: FTheme(
          data: AppTheme.light,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => copyText(context, 'text'),
                child: const Text('复制'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(find.text('复制失败，请重试'), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-feedback')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
