import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import 'javdb_models.dart';
import 'supplement_catalog.dart';
import 'supplement_state.dart';

/// Shares the existing favorites screen, retaining a separate account namespace.
final supplementSavedProvider =
    AsyncNotifierProvider<SupplementSaved, List<CatalogItem>>(
      SupplementSaved.new,
    );

class SupplementSaved extends AsyncNotifier<List<CatalogItem>> {
  ContentKind get kind => ContentKind.movie;
  String get prefix => 'javdb:${kind.name}:';
  Future<void> _pending = Future.value();

  Future<void> _serialize(Future<void> Function() action) {
    final session = ref.read(supplementSessionProvider);
    final owner = session?.owner, revision = session?.revision;
    final next = _pending.then((_) async {
      await future;
      if (!ref.mounted ||
          session?.available != true ||
          session?.owner != owner ||
          session?.revision != revision) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
      await action();
    });
    _pending = next.catchError((Object _) {});
    return next;
  }

  @override
  Future<List<CatalogItem>> build() async {
    ref.watch(supplementStatusProvider);
    ref.watch(supplementSessionProvider);
    return _cached();
  }

  Future<List<CatalogItem>> _cached() async {
    final session = ref.read(supplementSessionProvider);
    if (session?.available != true || session?.owner == null) return [];
    final owner = session!.owner!, revision = session.revision;
    final ids = await ref.read(localStoreProvider).favorites(owner: owner);
    if (!ref.mounted ||
        !session.available ||
        session.owner != owner ||
        session.revision != revision) {
      return [];
    }
    final items = await ref
        .read(catalogProvider)
        .summaries(ids.where((id) => id.startsWith(prefix)));
    if (kind == ContentKind.actress) {
      final order =
          (await ref
                  .read(localStoreProvider)
                  .records(
                    'favorite-order/$owner/actress',
                  ))['favorite-order/$owner/actress']
              ?.split('\n') ??
          [];
      final positions = {for (final (i, id) in order.indexed) id: i};
      items.sort(
        (a, b) => (positions[a.id] ?? order.length).compareTo(
          positions[b.id] ?? order.length,
        ),
      );
    }
    if (!ref.mounted ||
        !session.available ||
        session.owner != owner ||
        session.revision != revision) {
      return [];
    }
    return items;
  }

  Future<void> refresh() =>
      ref.read(supplementSessionProvider)?.available == true
      ? _serialize(_refresh)
      : Future.value();

  Future<void> setActor(CatalogItem item, bool selected) =>
      _serialize(() async {
        if (kind != ContentKind.actress) {
          throw StateError('Actor collection required');
        }
        final repo = ref.read(catalogProvider);
        if (repo is! SupplementCatalog) throw const CatalogFailure('当前内容暂不可用');
        final owner = repo.owner, revision = repo.session.revision;
        await repo.setActorFavorite(item, selected);
        final id = javdbActorCollectionId(item.id);
        final store = ref.read(localStoreProvider);
        final key = 'favorite-order/$owner/actress';
        final order = (await store.records(key))[key]?.split('\n') ?? [];
        await store.writeRecord(
          key,
          [if (selected) id, ...order.where((value) => value != id)].join('\n'),
        );
        final restored = await _cached();
        if (ref.mounted &&
            repo.session.available &&
            repo.owner == owner &&
            repo.session.revision == revision) {
          state = AsyncData(restored);
        }
      });

  Future<void> _refresh() async {
    final session = ref.read(supplementSessionProvider);
    if (session?.available != true || session?.owner == null) return;
    final owner = session!.owner!, revision = session.revision;
    final items = <CatalogItem>[], seen = <String>{};
    final repository = ref.read(catalogProvider);
    final cached = {
      for (final item in await repository.summaries(
        await ref.read(localStoreProvider).favorites(owner: owner),
      ))
        item.id: item,
    };
    for (var page = 1; page <= 100; page++) {
      final rows = await session.read(
        (api) => kind == ContentKind.actress
            ? api.collected(JavdbEntity.actor, page: page)
            : api.reviewMovies(JavdbWatchStatus.wantWatch, page: page),
      );
      if (!ref.mounted ||
          !session.available ||
          owner != session.owner ||
          revision != session.revision) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
      if (rows.isEmpty) {
        await ref
            .read(localStoreProvider)
            .replaceFavorites(kind, items, owner: owner);
        if (kind == ContentKind.actress) {
          await ref
              .read(localStoreProvider)
              .writeRecord(
                'favorite-order/$owner/actress',
                items.map((item) => item.id).join('\n'),
              );
        }
        if (ref.mounted &&
            session.available &&
            session.owner == owner &&
            session.revision == revision) {
          state = AsyncData(items);
        }
        return;
      }
      var added = false;
      for (final row in rows) {
        final id = row['id'];
        if (id is! String || id.isEmpty) throw const CatalogFailure('收藏列表格式异常');
        if (!seen.add(id)) continue;
        added = true;
        if (kind == ContentKind.actress) {
          items.add(SupplementCatalog.actor(row, zone: 0));
          continue;
        }
        var item = SupplementCatalog.movie(row, fc2Only: false);
        if (item.movieSource == null) {
          final source = cached[item.id]?.movieSource;
          if (source != null) {
            item = SupplementCatalog.movie(
              row,
              fc2Only: false,
              zoneHint: source == MovieSource.anime ? 4 : 0,
            );
          } else {
            // Only manual sync resolves missing classifications; never prefetch cards.
            final detail = await session.read((api) => api.movie(id));
            item = SupplementCatalog.movie(detail, fc2Only: false);
            if (item.id != 'javdb:movie:$id' || item.movieSource == null) {
              throw const CatalogFailure('收藏分类未确认，已有内容已保留');
            }
          }
        }
        items.add(item);
      }
      if (!added) break;
    }
    throw const CatalogFailure('收藏同步未完成，已有内容已保留');
  }
}

final supplementActorsProvider =
    AsyncNotifierProvider<SupplementActors, List<CatalogItem>>(
      SupplementActors.new,
    );

class SupplementActors extends SupplementSaved {
  @override
  ContentKind get kind => ContentKind.actress;
}
