import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_images.dart';

void main() {
  testWidgets(
    'user avatar has a separate 48dp target and accessible space action',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var opened = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            home: FTheme(
              data: AppTheme.light,
              child: Scaffold(
                body: Center(
                  child: ForumAvatar(
                    name: '虚构用户',
                    url: null,
                    referer: 'https://www.javbus.com/forum/',
                    size: 24,
                    onTap: () => opened++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final target = find.bySemanticsLabel('查看虚构用户的空间');
      expect(target, findsOneWidget);
      final rect = tester.getRect(target);
      expect(rect.width, 48);
      expect(rect.height, 48);
      await tester.tapAt(rect.topLeft + const Offset(2, 2));
      await tester.pump();
      expect(opened, 1);
      semantics.dispose();
    },
  );
}
