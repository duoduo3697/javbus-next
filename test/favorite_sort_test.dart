import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/profile/favorites_page.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'support.dart';

class SortCatalog extends TestCatalogRepository {
  SortCatalog(this.items);
  final List<CatalogItem> items;
  @override
  CatalogItem? find(String id) =>
      items.where((item) => item.id == id).firstOrNull;
}

void main() {
  testWidgets(
    'favorite posts sort by real collection date descending; unknown dates last and ties stable',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final items = [
        for (final (id, time) in [
          ('2', '2026-2-10 10:03'),
          ('8', null),
          ('1', '2026-1-2 12:00'),
          ('6', '2026-11-2 08:00:05'),
          ('4', '2026-12-3'),
          ('7', '2026-11-2 08:00:05'),
          ('9', '2026-2-30 10:00'),
        ])
          CatalogItem(
            id: 'javbus:post:$id',
            kind: ContentKind.post,
            title: '虚构收藏 $id',
            subtitle: '站内帖子收藏',
            body: '',
            collectedAt: time,
          ),
      ];
      final store = MemoryStore();
      for (final item in items) {
        await store.setFavorite(item.id, true, summary: item);
      }
      store.values['favorite-time/javbus:user:other/javbus:post:1'] =
          '2099-12-31 12:00';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            catalogProvider.overrideWithValue(SortCatalog(items)),
          ],
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            home: FTheme(
              data: AppTheme.light,
              child: const Scaffold(body: FavoritesPage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('帖子'));
      await tester.pumpAndSettle();
      List<String> order() => tester
          .widgetList<PostTile>(find.byType(PostTile))
          .map((tile) => tile.item.id)
          .toList();
      final expected = [
        for (final id in ['4', '6', '7', '2', '1', '8', '9']) 'javbus:post:$id',
      ];
      expect(order(), expected);
      expect(find.textContaining('2099'), findsNothing);
      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('帖子'));
      await tester.pumpAndSettle();
      expect(order(), expected);
      expect(tester.takeException(), isNull);
    },
  );
}
