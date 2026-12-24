import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/bounded_reads.dart';
import '../../shared/state/app_state.dart';
import 'javdb_models.dart';
import 'supplement_catalog.dart';
import 'supplement_state.dart';
import 'supplement_favorite_status.dart';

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
    final ids = await ref
        .read(localStoreProvider)
        .favorites(owner: owner, kind: kind);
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
                  .readRecord('favorite-order/$owner/actress'))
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

  Future<void> setWanted(CatalogItem item, bool selected) =>
      _serialize(() async {
        final repo = ref.read(catalogProvider);
        if (repo is! SupplementCatalog || kind != ContentKind.movie) {
          throw const CatalogFailure('当前内容暂不可用');
        }
        final owner = repo.owner, revision = repo.session.revision;
        await repo.setWanted(item, selected);
        if (!ref.mounted ||
            !repo.session.available ||
            repo.owner != owner ||
            repo.session.revision != revision) {
          return;
        }
        ref.invalidate(supplementFavoriteProvider(item.id));
        state = AsyncData([
          if (selected) item,
          for (final previous in state.requireValue)
            if (previous.id != item.id) previous,
        ]);
      });

  Future<void> setActor(CatalogItem item, bool selected) =>
      _serialize(() async {
        if (kind != ContentKind.actress) {
          throw StateError('Actor collection required');
        }
        final repo = ref.read(catalogProvider);
        if (repo is! SupplementCatalog) throw const CatalogFailure('当前内容暂不可用');
        final owner = repo.owner, revision = repo.session.revision;
        final summary = await repo.setActorFavorite(item, selected);
        final id = javdbActorCollectionId(item.id);
        final store = ref.read(localStoreProvider);
        final key = 'favorite-order/$owner/actress';
        final order = (await store.readRecord(key))?.split('\n') ?? [];
        await store.writeRecord(
          key,
          [if (selected) id, ...order.where((value) => value != id)].join('\n'),
        );
        if (ref.mounted &&
            repo.session.available &&
            repo.owner == owner &&
            repo.session.revision == revision) {
          state = AsyncData([
            if (selected) summary,
            for (final previous in state.requireValue)
              if (previous.id != id) previous,
          ]);
          final button = supplementFavoriteProvider(id);
          if (ref.read(button.exists)) {
            repo.rememberActorStatus(id, selected);
            ref.invalidate(button);
          }
        }
      });

  Future<void> _refresh() async {
    final session = ref.read(supplementSessionProvider);
    if (session?.available != true || session?.owner == null) return;
    final owner = session!.owner!, revision = session.revision;
    final items = <CatalogItem>[], seen = <String>{};
    final repository = ref.read(catalogProvider);
    void check() {
      if (!ref.mounted ||
          !session.available ||
          owner != session.owner ||
          revision != session.revision) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
    }

    for (var page = 1; page <= 100; page++) {
      final rows = await session.read(
        (api) => kind == ContentKind.actress
            ? api.collected(JavdbEntity.actor, page: page)
            : api.reviewMovies(JavdbWatchStatus.wantWatch, page: page),
      );
      check();
      if (rows.isEmpty) {
        if (kind == ContentKind.actress && repository is SupplementCatalog) {
          repository.invalidateActorStatus();
        }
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
          if (repository is SupplementCatalog) {
            final before = state.requireValue.map((item) => item.id).toSet();
            final after = items.map((item) => item.id).toSet();
            final changed = {
              ...before.difference(after),
              ...after.difference(before),
              if (kind == ContentKind.movie)
                ...repository.reconcileReviews(after),
            };
            for (final id in changed) {
              ref.invalidate(supplementFavoriteProvider(id));
            }
          }
          state = AsyncData(items);
        }
        return;
      }
      final entries = <CatalogItem>[];
      final movies = <String, Map<String, dynamic>>{};
      for (final row in rows) {
        final id = row['id'];
        if (id is! String || id.isEmpty) throw const CatalogFailure('收藏列表格式异常');
        if (!seen.add(id)) continue;
        if (kind == ContentKind.actress) {
          entries.add(SupplementCatalog.actor(row, zone: 0));
        } else {
          final item = SupplementCatalog.movie(row, fc2Only: false);
          entries.add(item);
          if (item.movieSource == null) movies[item.id] = row;
        }
      }
      if (entries.isEmpty) break;
      if (movies.isEmpty) {
        items.addAll(entries);
        continue;
      }
      // Look up only missing IDs, including summaries from browsing history.
      final cached = {
        for (final item in await repository.summaries(movies.keys))
          item.id: item,
      };
      check();
      items.addAll(
        await boundedReads(entries, (item) async {
          check();
          final row = movies[item.id];
          if (row == null) return item;
          final known = cached[item.id];
          if (known?.movieCode == item.movieCode &&
              known?.movieSource != null &&
              known!.movieSource != MovieSource.fc2) {
            return SupplementCatalog.movie(
              row,
              fc2Only: false,
              zoneHint: known.movieSource == MovieSource.anime ? 4 : 0,
            );
          }
          final id = row['id'] as String;
          final detail = repository is SupplementCatalog
              ? await repository.classifyMovie(id)
              : await session.read((api) => api.movie(id));
          check();
          final resolved = SupplementCatalog.movie(detail, fc2Only: false);
          if (resolved.id != item.id ||
              resolved.movieCode != item.movieCode ||
              resolved.movieSource == null) {
            throw const CatalogFailure('收藏分类未确认，已有内容已保留');
          }
          return resolved;
        }),
      );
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
