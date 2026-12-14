import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

CatalogItem actor(int index, {String suffix = '有碼'}) => CatalogItem(
  id: 'javbus:actress:$index',
  kind: ContentKind.actress,
  title: '虚构演员$index（$suffix）',
  subtitle: '演员资料',
  body: '',
);

void main() {
  test('actor display names omit badges while source identity and movie titles stay intact', () {
    for (final suffix in ['有碼', '無碼', '有码', '无码']) {
      final item = actor(1, suffix: suffix);
      expect(item.displayTitle, '虚构演员1');
      expect(item.title, contains(suffix));
      expect(item.id, 'javbus:actress:1');
    }
    const movie = CatalogItem(
      id: 'movie',
      kind: ContentKind.movie,
      title: '有码作品',
      subtitle: '',
      body: '',
    );
    expect(movie.displayTitle, movie.title);
  });
  for (final size in [
    const Size(320, 640),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets('compact actor grid fits $size dark=$dark with large text', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final theme = dark ? AppTheme.dark : AppTheme.light;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => ProviderScope(child: child!),
            theme: AppTheme.material(theme),
            home: FTheme(
              data: theme,
              child: Scaffold(
                body: CustomScrollView(
                  slivers: [
                    ItemGrid(items: [for (var i = 0; i < 20; i++) actor(i)]),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final avatar = find.descendant(
          of: find.byType(ItemCard).first,
          matching: find.byType(ClipRRect),
        );
        expect(tester.getSize(avatar), const Size(80, 80));
        expect(
          tester.widget<ClipRRect>(avatar).borderRadius,
          BorderRadius.circular(12),
        );
        expect(find.textContaining('演员资料'), findsNothing);
        expect(find.textContaining('有碼'), findsNothing);
        final name = tester.widget<Text>(find.text('虚构演员0'));
        expect(name.maxLines, 2);
        final card = tester.getSize(find.byType(ItemCard).first);
        expect(card.height, lessThan(170));
        expect(card.width, greaterThanOrEqualTo(48));
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('the full compact actor card remains tappable', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => ProviderScope(child: child!),
        theme: AppTheme.material(AppTheme.light),
        home: FTheme(
          data: AppTheme.light,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 112,
                height: 134,
                child: ItemCard(item: actor(1), onTap: () => opened = true),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('虚构演员1'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });
}
