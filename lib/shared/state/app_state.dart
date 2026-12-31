import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../data/catalog.dart';
import '../data/cache_snapshots.dart';
import '../../features/profile/profile_repository.dart';
import '../data/local_store.dart';
import '../data/favorite_order.dart';
import '../data/platform_actions.dart';
import '../../features/auth/auth_repository.dart';
import '../../features/auth/site_favorites.dart';
import '../../features/javdb/supplement_state.dart';
import '../../features/javdb/supplement_favorites.dart';

final preferencesProvider = Provider<SharedPreferences>(
  (ref) => throw StateError('preferencesProvider must be initialized'),
);
final localStoreProvider = Provider<LocalStore>(
  (ref) => throw StateError('localStoreProvider must be initialized'),
);
final catalogProvider = Provider<CatalogRepository>(
  (ref) => throw StateError('catalogProvider must be initialized'),
);
// Keep Bus, DB and FC2 writes independent. The old shared preference is
// read only until each of Bus and DB has its own explicit choice.
final movieRangeProvider = NotifierProvider<MovieRangeController, MovieRange>(
  () => MovieRangeController('library.bus.movieRange', MovieRange.busDefault),
);
final dbMovieRangeProvider = NotifierProvider<MovieRangeController, MovieRange>(
  () => MovieRangeController('library.db.movieRange', MovieRange.all),
);

class MovieRangeController extends Notifier<MovieRange> {
  MovieRangeController(this.preferenceKey, this.defaultRange);
  final String preferenceKey;
  final MovieRange defaultRange;

  MovieRange get fallback => _read('library.movieRange') ?? defaultRange;

  MovieRange? _read(String key) =>
      switch (ref.read(preferencesProvider).get(key)) {
        'all' => MovieRange.all,
        'magnet' => MovieRange.magnet,
        _ => null,
      };

  @override
  MovieRange build() => _read(preferenceKey) ?? fallback;

  Future<void> _pending = Future.value();
  Future<void> select(
    MovieRange value, {
    Future<void> Function()? beforePublish,
  }) {
    final operation = _pending.then((_) async {
      final prefs = ref.read(preferencesProvider);
      final previous = _read(preferenceKey);
      try {
        if (!await prefs.setString(preferenceKey, value.name)) {
          throw StateError('Movie range was not saved');
        }
        await beforePublish?.call();
      } catch (_) {
        // SharedPreferences mutates its in-memory cache even on failed writes.
        if (previous == null) {
          await prefs.remove(preferenceKey);
        } else {
          await prefs.setString(preferenceKey, previous.name);
        }
        rethrow;
      }
      state = value;
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}

final catalogDetailProvider = AsyncNotifierProvider.autoDispose
    .family<CatalogDetail, CatalogItem?, String>(
      CatalogDetail.new,
      retry: (_, _) => null,
    );

class CatalogDetail extends AsyncNotifier<CatalogItem?> {
  CatalogDetail(this.id);
  final String id;
  int _generation = 0;

  @override
  Future<CatalogItem?> build() {
    _generation++;
    if (isSupplementCatalogId(id)) ref.watch(supplementStatusProvider);
    if (ref.watch(authRepositoryProvider) != null) {
      ref.watch(
        profileProvider.select(
          (p) => (p.asData?.value.owner, p.asData?.value.sessionValid),
        ),
      );
    }
    return ref.watch(catalogProvider).load(id);
  }

  // Publish the actual response, including transient works and favorite state.
  Future<CatalogItem?> refresh({bool includeActorWorks = true}) async {
    final generation = ++_generation;
    final repo = ref.read(catalogProvider);
    final item = repo is CatalogSnapshots
        ? await (repo as CatalogSnapshots).refreshDetail(
            id,
            includeActorWorks: includeActorWorks,
          )
        : await repo.load(id);
    if (!ref.mounted || generation != _generation) return null;
    if (item != null) state = AsyncData(item);
    return item;
  }
}

// Keep unrelated tabs subscribed without reloading their summaries on a
// change elsewhere. A manual sync also invalidates metadata for the same IDs.
class _FavoriteIds {
  _FavoriteIds(Set<String> saved, ContentKind kind)
    : ids = [
        for (final id in saved)
          if (!isRemoteContentId(id) || id.startsWith('javbus:${kind.name}:'))
            id,
      ];
  final List<String> ids;
  @override
  bool operator ==(Object other) =>
      other is _FavoriteIds && listEquals(ids, other.ids);
  @override
  int get hashCode => Object.hashAll(ids);
}

final _favoriteMetadataProvider = Provider.autoDispose
    .family<Object, (String, ContentKind)>((ref, scope) => Object());

final favoriteItemsProvider =
    FutureProvider.family<
      List<({CatalogItem item, String? collectedAt, int? recentOrder})>,
      (String, ContentKind)
    >((ref, scope) async {
      final (owner, kind) = scope;
      final current = ref.watch(
        profileProvider.select((p) => p.asData?.value.owner),
      );
      if (current != owner) return [];
      ref.watch(_favoriteMetadataProvider(scope));
      final scoped = await ref.watch(
        favoritesProvider.selectAsync((saved) => _FavoriteIds(saved, kind)),
      );
      if (!ref.mounted ||
          ref.read(profileProvider).asData?.value.owner != owner) {
        return [];
      }
      final repository = ref.watch(catalogProvider);
      final store = ref.watch(localStoreProvider);
      final supplementOwner = kind == ContentKind.post
          ? null
          : ref.watch(supplementSessionProvider)?.owner;
      final extra = switch (kind) {
        ContentKind.movie => await ref.watch(supplementSavedProvider.future),
        ContentKind.actress => await ref.watch(supplementActorsProvider.future),
        ContentKind.post => const <CatalogItem>[],
      };
      if (!ref.mounted) return [];
      final items = scoped.ids.isEmpty
          ? const <CatalogItem>[]
          : await repository.summaries(scoped.ids);
      final prefix = 'favorite-time/$owner/';
      final times = kind == ContentKind.post && items.isNotEmpty
          ? await store.records('${prefix}javbus:post:')
          : <String, String>{};
      final order = await store.readRecord(
        'favorite-order/$owner/${kind.name}',
      );
      final recentOrder = {
        if (order != null)
          for (final (index, id) in order.split('\n').indexed) id: index,
      };
      final localOrder = <String, int>{};
      if (kind == ContentKind.movie) {
        localOrder.addAll(await favoriteActionOrder(store, owner));
        if (supplementOwner != null) {
          localOrder.addAll(await favoriteActionOrder(store, supplementOwner));
        }
      }
      if (!ref.mounted ||
          ref.read(profileProvider).asData?.value.owner != owner ||
          (kind != ContentKind.post &&
              ref.read(supplementSessionProvider)?.owner != supplementOwner)) {
        return [];
      }
      return [
        for (final item in items)
          (
            item: item,
            collectedAt: times['$prefix${item.id}'],
            recentOrder: localOrder[item.id] ?? recentOrder[item.id],
          ),
        for (final item in extra)
          (item: item, collectedAt: null, recentOrder: localOrder[item.id]),
      ];
    });
final themeProvider = NotifierProvider<ThemeController, ThemeMode>(
  ThemeController.new,
);

class ThemeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() =>
      AppTheme.mode(ref.read(preferencesProvider).getString('theme'));
  Future<void> select(ThemeMode mode) async {
    if (!await ref.read(preferencesProvider).setString('theme', mode.name)) {
      throw StateError('Appearance preference was not saved');
    }
    state = mode;
    unawaited(ref.read(platformActionsProvider).syncTheme(mode.name));
  }
}

final favoritesProvider =
    AsyncNotifierProvider<FavoritesController, Set<String>>(
      FavoritesController.new,
    );

// A restored session is not a new login. Only a successful interactive login
// starts one read-only pass; ordinary verification and tab changes do not.
final loginFavoriteSyncProvider = FutureProvider<Map<ContentKind, String>>((
  ref,
) async {
  final session = ref.watch(
    profileProvider.select(
      (value) => (value.asData?.value.owner, value.asData?.value.sessionValid),
    ),
  );
  final auth = ref.watch(authRepositoryProvider);
  if (auth == null ||
      session.$2 != true ||
      auth.loginRevision != auth.revision) {
    return {};
  }
  final ticket = auth.revision;
  final controller = ref.read(favoritesProvider.notifier);
  await ref.read(favoritesProvider.future);
  final errors = <ContentKind, String>{};
  final loginRead = ref.read(siteFavoritesProvider)?.loginReader();
  for (final kind in ContentKind.values) {
    if (!ref.mounted || !auth.verified || auth.revision != ticket) return {};
    try {
      await controller.refresh(kind: kind, loginRead: loginRead);
    } catch (error) {
      errors[kind] = error is CatalogFailure ? error.message : '收藏同步失败';
    }
  }
  return errors;
}, retry: (_, _) => null);

class FavoritesController extends AsyncNotifier<Set<String>> {
  final _pending = <ContentKind, Future<void>>{};
  @override
  Future<Set<String>> build() async {
    _pending.clear();
    final selected = ref.watch(
      profileProvider.select((value) => value.asData?.value.owner),
    );
    final requestedOwner =
        selected ?? (await ref.watch(profileProvider.future)).owner;
    final store = ref.read(localStoreProvider);
    return {...await store.favorites(owner: requestedOwner)};
  }

  String get owner =>
      ref.read(profileProvider).asData?.value.owner ?? 'javbus:guest';
  // Reserve all affected kinds together. A movie detail can also update actors.
  Future<void> _serialize(
    Iterable<ContentKind> kinds,
    Future<void> Function() action,
  ) {
    final keys = kinds.toSet();
    final previous = {for (final kind in keys) ?_pending[kind]};
    final operation = Future.wait(previous).then((_) => action());
    final done = operation.catchError((Object _) {});
    for (final kind in keys) {
      _pending[kind] = done;
    }
    return operation;
  }

  ContentKind? _kind(String id) => ContentKind.values
      .where((kind) => id.startsWith('javbus:${kind.name}:'))
      .firstOrNull;

  Future<void> refresh({
    ContentKind? kind,
    Future<FavoriteBatch> Function(ContentKind)? loginRead,
  }) {
    final requestedOwner = owner;
    final auth = ref.read(authRepositoryProvider);
    final ticket = auth?.revision;
    return _serialize(kind == null ? ContentKind.values : [kind], () async {
      await future;
      if (owner != requestedOwner || auth?.revision != ticket) {
        throw const CatalogFailure('账号状态已变化');
      }
      final store = ref.read(localStoreProvider);
      final remote = ref.read(siteFavoritesProvider);
      final Set<String> saved;
      if (remote != null &&
          requestedOwner.startsWith('javbus:user:') &&
          kind != null) {
        final (items, postIds) = await (loginRead ?? remote.fetch)(kind);
        if (owner != requestedOwner || auth?.revision != ticket) {
          throw const CatalogFailure('账号状态已变化');
        }
        await store.replaceFavorites(
          kind,
          items,
          owner: requestedOwner,
          postFavoriteIds: postIds,
        );
        await store.writeRecord(
          'favorite-order/$requestedOwner/${kind.name}',
          kind == ContentKind.post || items.isEmpty
              ? null
              : items.map((item) => item.id).join('\n'),
        );
        saved = {for (final item in items) item.id};
      } else {
        saved = await store.favorites(owner: requestedOwner);
      }
      if (ref.mounted && owner == requestedOwner && auth?.revision == ticket) {
        for (final domain in kind == null ? ContentKind.values : [kind]) {
          ref.invalidate(_favoriteMetadataProvider((requestedOwner, domain)));
        }
        // Merge the validated, committed list with the latest other domains.
        if (kind == null || !requestedOwner.startsWith('javbus:user:')) {
          state = AsyncData(saved);
        } else {
          state = AsyncData({
            for (final id in state.requireValue)
              if (_kind(id) != kind) id,
            for (final id in saved)
              if (_kind(id) == kind) id,
          });
        }
      }
    });
  }

  Future<void> toggle(String id, {CatalogItem? item, bool? value}) {
    final requestedOwner = owner;
    final auth = ref.read(authRepositoryProvider);
    final ticket = auth?.revision;
    final kind = _kind(id);
    return _serialize(kind == null ? ContentKind.values : [kind], () async {
      if (owner != requestedOwner || auth?.revision != ticket) {
        throw StateError('Identity changed');
      }
      final current = await future;
      if (owner != requestedOwner || auth?.revision != ticket) {
        throw StateError('Identity changed');
      }
      final selected = value ?? !current.contains(id);
      final summary = selected
          ? item?.id == id
                ? item
                : await ref.read(catalogProvider).summary(id)
          : null;
      if (selected && isRemoteContentId(id) && summary == null) {
        throw const CatalogFailure('资料未能保存，请重新打开详情后重试');
      }
      if (owner != requestedOwner || auth?.revision != ticket) {
        throw StateError('Identity changed');
      }
      String? postFavoriteId;
      final remote = ref.read(siteFavoritesProvider);
      if (remote != null && requestedOwner.startsWith('javbus:user:')) {
        if (!isRemoteContentId(id)) {
          throw const CatalogFailure('内容标识无效，无法写入站内收藏');
        }
        final entity = item?.id == id
            ? item
            : await ref.read(catalogProvider).summary(id);
        if (entity == null) throw const CatalogFailure('内容资料未能读取，请重新打开详情');
        postFavoriteId = await remote.set(entity, selected);
        if (owner != requestedOwner || auth?.revision != ticket) {
          throw const CatalogFailure('账号状态已变化');
        }
      }
      await ref
          .read(localStoreProvider)
          .setFavorite(
            id,
            selected,
            owner: requestedOwner,
            summary: summary,
            postFavoriteId: postFavoriteId,
          );
      if (kind != null && (!selected || !current.contains(id))) {
        final store = ref.read(localStoreProvider);
        if (kind == ContentKind.movie) {
          await recordFavoriteAction(store, requestedOwner, id, selected);
        }
        final key = 'favorite-order/$requestedOwner/${kind.name}';
        final recent = (await store.readRecord(key))?.split('\n') ?? <String>[];
        recent.remove(id);
        if (selected) recent.insert(0, id);
        // Retain compatibility with the site's historical sequence.
        await store.writeRecord(key, recent.isEmpty ? null : recent.join('\n'));
      }
      if (!ref.mounted || owner != requestedOwner || auth?.revision != ticket) {
        return;
      }
      final updated = {...state.requireValue};
      if (selected) {
        updated.add(id);
      } else {
        updated.remove(id);
      }
      if (owner == requestedOwner && auth?.revision == ticket) {
        state = AsyncData(updated);
      }
    });
  }

  // The detail owns only its automatic favorite lookup. A user action queued
  // behind it must still obtain its own fresh controls and verify the write.
  VoidCallback? observeDetail(CatalogItem item) {
    CancelToken? lookup = item.isRemoteActress || item.isRemotePost
        ? CancelToken()
        : null;
    unawaited(
      observe(item, cancelToken: lookup).catchError((Object _) {}).whenComplete(
        () {
          lookup = null;
        },
      ),
    );
    return lookup == null ? null : () => lookup?.cancel();
  }

  Future<void> observe(CatalogItem item, {CancelToken? cancelToken}) {
    final requestedOwner = owner;
    final auth = ref.read(authRepositoryProvider);
    if (auth?.verified != true || !requestedOwner.startsWith('javbus:user:')) {
      return Future.value();
    }
    final ticket = auth!.revision;
    return _serialize(
      [
        item.kind,
        for (final id in item.movieInfo?.siteFavorites.keys ?? const <String>[])
          ?_kind(id),
      ],
      () async {
        if (!ref.mounted || cancelToken?.isCancelled == true) return;
        auth.check(ticket);
        await future;
        if (!ref.mounted || cancelToken?.isCancelled == true) return;
        final info = item.movieInfo;
        final states = <String, bool>{};
        if (info?.favoriteOwner == requestedOwner &&
            info?.favoriteRevision == auth.client.favoriteRevision &&
            auth.client.favoriteWrites == 0) {
          states.addAll(
            Map.fromEntries(
              info!.siteFavorites.entries.where(
                (e) => isRemoteContentId(e.key),
              ),
            ),
          );
        }
        if (item.isRemoteActress || item.isRemotePost) {
          final status = ref
              .read(siteFavoritesProvider)!
              .status(item, cancelToken: cancelToken);
          // Release the queue even if a shared search or profile
          // fetch must continue for another reader.
          final selected = cancelToken == null
              ? await status
              : await Future.any<bool?>([
                  status,
                  cancelToken.whenCancel.then<bool?>((_) => null),
                ]);
          if (selected == null) return;
          states[item.id] = selected;
        }
        if (!ref.mounted ||
            cancelToken?.isCancelled == true ||
            states.isEmpty) {
          return;
        }
        auth.check(ticket);
        if (owner != requestedOwner) return;
        final entities = {
          item.id: item,
          for (final actor in info?.actresses ?? <CatalogItem>[])
            actor.id: actor,
        };
        await ref
            .read(localStoreProvider)
            .observeFavorites(requestedOwner, states, entities);
        if (ref.mounted && owner == requestedOwner && auth.revision == ticket) {
          final updated = {...state.requireValue};
          for (final e in states.entries) {
            e.value ? updated.add(e.key) : updated.remove(e.key);
          }
          state = AsyncData(updated);
        }
      },
    );
  }
}

final historyProvider = NotifierProvider<HistoryController, List<String>>(
  HistoryController.new,
);

// The guest FC2-only route must never expose site forum history.
final fc2HistoryProvider = NotifierProvider<HistoryController, List<String>>(
  () => HistoryController(fc2Only: true),
);

class HistoryController extends Notifier<List<String>> {
  HistoryController({this.fc2Only = false});
  final bool fc2Only;
  String get _key => fc2Only ? 'history.fc2' : 'history.search';

  @override
  List<String> build() {
    final prefs = ref.read(preferencesProvider);
    final saved = prefs.getStringList(_key);
    if (saved != null) return saved;
    if (fc2Only) return [];
    // Legacy records have per-list order but no shared timestamp.
    final films = prefs.getStringList('history.library') ?? [];
    final posts = prefs.getStringList('history.forum') ?? [];
    final merged = <String>{};
    for (var i = 0; i < films.length || i < posts.length; i++) {
      if (i < films.length) merged.add(films[i].trim());
      if (i < posts.length) merged.add(posts[i].trim());
    }
    return merged.where((s) => s.isNotEmpty).take(40).toList();
  }

  Future<void> _pending = Future.value();
  Future<void> remember(String term) => _write(term.trim());
  Future<void> clear() => _write(null);
  Future<void> _write(String? term) {
    final operation = _pending.then((_) async {
      if (!ref.mounted || term == '') return;
      final prefs = ref.read(preferencesProvider);
      final list = term == null
          ? <String>[]
          : [term, ...state.where((entry) => entry != term)].take(40).toList();
      if (!await prefs.setStringList(_key, list)) throw StateError('搜索历史未保存');
      if (ref.mounted) state = list;
      if (!fc2Only && term == null) {
        for (final key in ['history.library', 'history.forum']) {
          if (prefs.containsKey(key) && !await prefs.remove(key)) {
            throw StateError('历史清空失败');
          }
        }
      }
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}
