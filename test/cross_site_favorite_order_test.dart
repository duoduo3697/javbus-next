import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/supplement_favorites.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/features/profile/profile_repository.dart';

import 'favorite_sort_test.dart' show SortCatalog;
import 'supplement_test.dart' show supplement;
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('confirmed DB and Bus additions share recent order across restart and manual sync', () async {
    final f = await supplement();
    final store = MemoryStore();
    const bus = CatalogItem(
      id: 'javbus:movie:TEST-001',
      kind: ContentKind.movie,
      title: 'TEST-001',
      subtitle: '',
      body: '',
    );
    final repo = SupplementCatalog(SortCatalog([bus]), f.session, store);
    addTearDown(repo.dispose);
    ProviderContainer open() => ProviderContainer(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(repo),
        supplementSessionProvider.overrideWithValue(f.session),
      ],
    );
    var c = open();
    await store.setFavorite(bus.id, true, summary: bus);
    await store.writeRecord('favorite-order/javbus:guest/movie', bus.id);
    final db = SupplementCatalog.movie(f.site.movie());
    await repo.setWanted(db, true);
    Future<List<String>> order() async {
      await c.read(profileProvider.future);
      final entries = [
        ...await c.read(
          favoriteItemsProvider(('javbus:guest', ContentKind.movie)).future,
        ),
      ];
      entries.sort(
        (a, b) => (a.recentOrder ?? 0x7fffffffffffffff).compareTo(
          b.recentOrder ?? 0x7fffffffffffffff,
        ),
      );
      return entries.map((e) => e.item.id).toList();
    }

    expect(await order(), [db.id, bus.id]);
    c.dispose();
    c = open();
    addTearDown(() => c.dispose());
    expect(await order(), [db.id, bus.id]);
    await c.read(supplementSavedProvider.notifier).refresh();
    expect(await order(), [db.id, bus.id]);
    final actions = await store.records('favorite-action/');
    expect(actions.keys, ['favorite-action/javdb:user:101/${db.id}']);
    final controller = c.read(favoritesProvider.notifier);
    await controller.toggle(bus.id, value: false);
    await controller.toggle(bus.id, value: true, item: bus);
    expect(await order(), [bus.id, db.id]);
    // Re-reading an existing remote favorite is not a new action.
    await repo.setWanted(db, true);
    c.invalidate(supplementSavedProvider);
    expect(await order(), [bus.id, db.id]);
    await repo.setWanted(db, false);
    c.invalidate(supplementSavedProvider);
    expect(await order(), [bus.id]);
    expect(await store.records('favorite-action/javdb:user:101/'), isEmpty);
    expect(await store.records('favorite-time/javdb:user:101/'), isEmpty);
  });
}
