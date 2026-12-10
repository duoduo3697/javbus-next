import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('resource colors and accessible selection dark=$dark', (
      tester,
    ) async {
      var pressed = false;
      final theme = dark ? AppTheme.dark : AppTheme.light;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.material(theme),
          builder: (_, child) => FTheme(data: theme, child: child!),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: Wrap(
                children: [
                  ContentTag.resource(label: '高清', compact: true),
                  ContentTag.resource(label: '字幕', compact: true),
                  ContentTag.resource(label: '磁力', compact: true),
                  ContentTag.resource(label: '未知字幕分类', compact: true),
                  ContentTag.resource(
                    label: 'HD',
                    compact: true,
                    selected: true,
                    onPressed: () => pressed = true,
                  ),
                  const ContentTag(label: '普通分类'),
                  ContentTag(
                    label: 'editable.test',
                    soft: true,
                    onDeleted: () => pressed = true,
                  ),
                  ContentTag(
                    label: 'busy.test',
                    soft: true,
                    enabled: false,
                    onDeleted: () => pressed = true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      Color? ink(String label) =>
          tester.widget<Text>(find.text(label)).style!.color;
      expect(ink('高清'), ink('HD'));
      expect(ink('高清'), isNot(ink('字幕')));
      expect(ink('磁力'), theme.colors.primary);
      expect(ink('未知字幕分类'), theme.colors.mutedForeground);
      expect(ink('普通分类'), theme.colors.foreground);
      final button = find.byType(TextButton);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
      expect(
        find.ancestor(
          of: button,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.selected == true,
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(button);
      expect(pressed, isTrue);
      pressed = false;
      final disabled = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, FLucideIcons.x).last,
      );
      expect(disabled.onPressed, isNull);
      final remove = find.byTooltip('移除 editable.test');
      expect(tester.getSize(remove).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(remove).height, greaterThanOrEqualTo(48));
      await tester.tap(remove);
      expect(pressed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
