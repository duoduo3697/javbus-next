import 'package:jnext/shared/data/local_store.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'dart:convert';

class MemoryStore implements LocalStore {
  @override
  Future<void> replaceFavorites(
    ContentKind kind,
    List<CatalogItem> items, {
    required String owner,
    Map<String, String> postFavoriteIds = const {},
  }) async {
    if (failWrites) throw StateError('unavailable');
    final prefix =
        '${owner.startsWith('javdb:user:') ? 'javdb' : 'javbus'}:${kind.name}:';
    final timePrefix = 'favorite-time/$owner/$prefix';
    values.removeWhere((key, _) => key.startsWith(timePrefix));
    if (kind == ContentKind.post) {
      values.removeWhere(
        (key, _) => key.startsWith(PostFavoriteId.key(owner, prefix)),
      );
    }
    final saved = savedFor(owner);
    saved.removeWhere((id) => id.startsWith(prefix));
    for (final item in items) {
      saved.add(item.id);
      final favid = postFavoriteIds[item.id];
      if (favid != null) {
        values[PostFavoriteId.key(owner, item.id)] = PostFavoriteId.encode(
          owner,
          item.id,
          favid,
        );
      }
      _saveSummary(item, favoriteOwner: owner);
    }
  }

  final Set<String> saved = {};
  final owners = <String, Set<String>>{};
  Set<String> savedFor(String owner) => owner == 'javbus:guest'
      ? saved
      : owners.putIfAbsent(owner, () => <String>{});
  bool failWrites = false;
  @override
  Future<Set<String>> favorites({
    String owner = 'javbus:guest',
    ContentKind? kind,
  }) async => {
    for (final id in savedFor(owner))
      if (kind == null ||
          id.startsWith(
            "${owner.startsWith('javdb:') ? 'javdb' : 'javbus'}:${kind.name}:",
          ))
        id,
  };
  @override
  Future<void> observeFavorites(
    String owner,
    Map<String, bool> states,
    Map<String, CatalogItem> entities,
  ) async {
    for (final e in states.entries) {
      await setFavorite(e.key, e.value, owner: owner, summary: entities[e.key]);
    }
  }

  @override
  Future<void> setFavorite(
    String id,
    bool value, {
    String owner = 'javbus:guest',
    CatalogItem? summary,
    String? postFavoriteId,
  }) async {
    if (failWrites) throw StateError('unavailable');
    _saveSummary(summary, favoriteOwner: value ? owner : null);
    if (value) {
      savedFor(owner).add(id);
      if (postFavoriteId != null) {
        values[PostFavoriteId.key(owner, id)] = PostFavoriteId.encode(
          owner,
          id,
          postFavoriteId,
        );
      }
    } else {
      savedFor(owner).remove(id);
      values.remove('favorite-time/$owner/$id');
      values.remove(PostFavoriteId.key(owner, id));
    }
  }

  final values = <String, String>{};
  final histories = <String, List<String>>{};
  @override
  Future<Map<String, DateTime>> historyTimes(String kind) async => {
    for (final id in histories[kind] ?? const <String>[])
      id: DateTime(2025, 1, 2, 12),
  };
  @override
  Future<String?> readRecord(String key) async => values[key];
  @override
  Future<Map<String, String>> readRecords(Iterable<String> keys) async => {
    for (final key in keys) key: ?values[key],
  };
  @override
  Future<Map<String, String>> records(String prefix) async =>
      Map.fromEntries(values.entries.where((e) => e.key.startsWith(prefix)));
  @override
  Future<void> removeHistories(String kind, List<String> ids) async {
    for (final id in ids) {
      await removeHistory(kind, id: id);
    }
  }

  @override
  Future<void> writeRecords(Map<String, String?> changes) async {
    for (final entry in changes.entries) {
      await writeRecord(entry.key, entry.value);
    }
  }

  @override
  Future<void> writeRecord(String key, String? data) async {
    if (failWrites) throw StateError('unavailable');
    if (data == null) {
      values.remove(key);
    } else {
      values[key] = data;
    }
  }

  @override
  Future<Map<String, String>> listDrafts(String prefix) async =>
      Map.fromEntries(drafts.entries.where((e) => e.key.startsWith(prefix)));
  @override
  Future<List<String>> history(String kind) async => [...?histories[kind]];
  @override
  Future<void> visit(String id, String kind, {CatalogItem? summary}) async {
    _saveSummary(summary);
    histories[kind] = [
      id,
      ...?histories[kind]?.where((e) => e != id),
    ].take(500).toList();
  }

  void _saveSummary(CatalogItem? item, {String? favoriteOwner}) {
    if (item == null || !item.isRemote) return;
    if (favoriteOwner != null && item.collectedAt != null) {
      values['favorite-time/$favoriteOwner/${item.id}'] = item.collectedAt!;
    }
    values['catalog-summary/${item.id}'] = jsonEncode({
      'title': item.title,
      'subtitle': item.subtitle,
      'releaseDate': item.releaseDate,
      'movieCode': item.movieCode,
      'movieSource': item.movieSource?.name,
      'resourceTags': item.resourceTags,
      'page': item.pageUrl,
      'cover': item.coverUrl,
    });
  }

  @override
  Future<void> removeHistory(String kind, {String? id}) async {
    if (id == null) {
      histories[kind] = [];
    } else {
      histories[kind]?.remove(id);
    }
  }

  final Map<String, String> drafts = {};
  @override
  Future<String?> readDraft(String key) async => drafts[key];
  @override
  Future<void> writeDraft(String key, String? data) async {
    if (failWrites) throw StateError('unavailable');
    if (data == null) {
      drafts.remove(key);
      values.remove('forum-pending/$key');
    } else {
      drafts[key] = data;
    }
  }
}

class TestCatalogRepository implements CatalogRepository {
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async =>
      const ContentPage([], null);
  @override
  CatalogItem? find(String id) => null;
  @override
  Future<CatalogItem?> load(String id) async => find(id);
  @override
  Future<CatalogItem?> summary(String id) async => find(id);
  @override
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  }) async => [for (final id in ids) ?await summary(id)];
  @override
  Future<List<CatalogGenre>> fetchGenres() async => [];
  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) async => [];
}
