import 'package:sqflite/sqflite.dart';

import 'dart:convert';

import 'catalog.dart';
import 'local_backup_store.dart';

// Keep the identity binding with the value so a damaged or misplaced
// record cannot silently select another account's or thread's favorite.
abstract final class PostFavoriteId {
  static String key(String owner, String id) => 'post-favorite-id/$owner/$id';
  static String encode(String owner, String id, String favid) {
    if (!RegExp(r'^javbus:user:[1-9]\d*$').hasMatch(owner) ||
        !RegExp(r'^javbus:post:[1-9]\d*$').hasMatch(id) ||
        !RegExp(r'^[1-9]\d*$').hasMatch(favid)) {
      throw ArgumentError('Invalid post favorite');
    }
    return '$owner/$id/$favid';
  }

  static String? decode(String owner, String id, String? data) {
    final prefix = '$owner/$id/';
    if (data == null || !data.startsWith(prefix)) return null;
    final favid = data.substring(prefix.length);
    return RegExp(r'^[1-9]\d*$').hasMatch(favid) ? favid : null;
  }
}

abstract interface class LocalStore {
  Future<Set<String>> favorites({
    String owner = 'javbus:guest',
    ContentKind? kind,
  });
  Future<void> observeFavorites(
    String owner,
    Map<String, bool> states,
    Map<String, CatalogItem> entities,
  );
  Future<void> setFavorite(
    String id,
    bool value, {
    String owner = 'javbus:guest',
    CatalogItem? summary,
    String? postFavoriteId,
  });
  Future<void> replaceFavorites(
    ContentKind kind,
    List<CatalogItem> items, {
    required String owner,
    Map<String, String> postFavoriteIds = const {},
  });
  Future<String?> readRecord(String key);
  Future<Map<String, String>> readRecords(Iterable<String> keys);
  Future<Map<String, String>> records(String prefix);
  Future<void> writeRecord(String key, String? data);
  Future<void> writeRecords(Map<String, String?> changes);
  Future<void> removeHistories(String kind, List<String> ids);
  Future<Map<String, String>> listDrafts(String prefix);
  Future<List<String>> history(String kind);

  /// The same IDs in the same order as history(kind), newest first.
  Future<Map<String, DateTime>> historyTimes(String kind);
  Future<void> visit(String id, String kind, {CatalogItem? summary});
  Future<void> removeHistory(String kind, {String? id});
  Future<String?> readDraft(String key);
  Future<void> writeDraft(String key, String? data);
}

/// Account-scoped favorites, drafts and reading records. Opening remains lazy.
class SqliteLocalStore implements LocalStore, LocalBackupStore {
  Future<Database>? _database;
  Future<Database> get _db => _database ??= _open();
  Future<Database> _open() async => openDatabase(
    '${await getDatabasesPath()}/jnext.db',
    version: 3,
    onUpgrade: (db, old, _) async {
      if (old < 2) await _createForumTables(db);
      if (old < 3) await _createProfileTables(db);
    },
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE favorites (owner TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY(owner, id))',
      );
      await _createForumTables(db);
      await _createProfileTables(db);
    },
  );
  Future<void> _createProfileTables(Database db) async {
    await db.execute(
      'CREATE TABLE feature_data (key TEXT PRIMARY KEY, data TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE history (id TEXT NOT NULL, kind TEXT NOT NULL, visited INTEGER NOT NULL, PRIMARY KEY(kind, id))',
    );
    await db.execute(
      'CREATE INDEX history_time ON history(kind, visited DESC)',
    );
  }

  @override
  Future<String?> readRecord(String key) async {
    final rows = await (await _db).query(
      'feature_data',
      columns: ['data'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.firstOrNull?['data'] as String?;
  }

  @override
  Future<Map<String, String>> readRecords(Iterable<String> keys) async {
    final unique = keys.toSet().toList();
    final result = <String, String>{};
    // Keep every query below the 999-variable limit on older SQLite builds.
    const batchSize = 900;
    for (var start = 0; start < unique.length; start += batchSize) {
      final end = (start + batchSize).clamp(0, unique.length);
      final batch = unique.sublist(start, end);
      final rows = await (await _db).query(
        'feature_data',
        where: 'key IN (${List.filled(batch.length, '?').join(',')})',
        whereArgs: batch,
      );
      for (final row in rows) {
        result[row['key']! as String] = row['data']! as String;
      }
    }
    return result;
  }

  // With BINARY collation the next ASCII delimiter bounds the whole namespace.
  // Keep other prefixes literal, including any SQL wildcard characters.
  static String? _prefixEnd(String prefix) => switch (prefix) {
    _ when prefix.endsWith('/') => '${prefix.substring(0, prefix.length - 1)}0',
    _ when prefix.endsWith(':') => '${prefix.substring(0, prefix.length - 1)};',
    _ => null,
  };
  Future<Map<String, String>> _prefixed(String table, String prefix) async {
    final end = _prefixEnd(prefix);
    final rows = await (await _db).query(
      table,
      where: end == null
          ? 'substr(key, 1, length(?)) = ?'
          : 'key >= ? AND key < ?',
      whereArgs: [prefix, end ?? prefix],
    );
    return {
      for (final row in rows) row['key']! as String: row['data']! as String,
    };
  }

  @override
  Future<Map<String, String>> records(String prefix) =>
      _prefixed('feature_data', prefix);

  @override
  Future<void> writeRecords(Map<String, String?> changes) async {
    if (changes.isEmpty) return;
    final batch = (await _db).batch();
    for (final entry in changes.entries) {
      if (entry.value == null) {
        batch.delete('feature_data', where: 'key = ?', whereArgs: [entry.key]);
      } else {
        batch.insert('feature_data', {
          'key': entry.key,
          'data': entry.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> writeRecord(String key, String? data) async {
    final db = await _db;
    if (data == null) {
      await db.delete('feature_data', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert('feature_data', {
        'key': key,
        'data': data,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  @override
  Future<Map<String, String>> listDrafts(String prefix) =>
      _prefixed('drafts', prefix);

  @override
  Future<List<String>> history(String kind) async => (await (await _db).query(
    'history',
    columns: ['id'],
    where: 'kind = ?',
    whereArgs: [kind],
    orderBy: 'visited DESC, rowid DESC',
    limit: 500,
  )).map((row) => row['id']! as String).toList();
  @override
  Future<Map<String, DateTime>> historyTimes(String kind) async => {
    for (final row in await (await _db).query(
      'history',
      columns: ['id', 'visited'],
      where: 'kind = ?',
      whereArgs: [kind],
      orderBy: 'visited DESC, rowid DESC',
      limit: 500,
    ))
      row['id']! as String: DateTime.fromMicrosecondsSinceEpoch(
        row['visited']! as int,
      ),
  };
  @override
  Future<void> visit(String id, String kind, {CatalogItem? summary}) async {
    await (await _db).transaction((db) async {
      final batch = db.batch();
      _saveSummary(batch, summary, skipUnchanged: true);
      batch.insert('history', {
        'id': id,
        'kind': kind,
        'visited': DateTime.now().microsecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      // Count on history_time. Only order the overflow, oldest first, using
      // the exact reverse of history() for rows with the same timestamp.
      batch.rawQuery(
        'SELECT id FROM history WHERE kind = ? ORDER BY visited ASC, rowid ASC '
        'LIMIT (SELECT MAX(COUNT(*) - 500, 0) FROM history WHERE kind = ?)',
        [kind, kind],
      );
      final results = await batch.commit();
      final evicted = results.last as List;
      if (evicted.isNotEmpty) {
        await _removeRows(db, kind, [
          for (final row in evicted) row['id']! as String,
        ]);
      }
    });
  }

  Future<void> _removeRows(
    DatabaseExecutor db,
    String kind,
    List<String> ids,
  ) async {
    for (var start = 0; start < ids.length; start += 500) {
      final batch = ids.sublist(start, (start + 500).clamp(0, ids.length));
      final slots = List.filled(batch.length, '?').join(',');
      await db.delete(
        'history',
        where: 'kind = ? AND id IN ($slots)',
        whereArgs: [kind, ...batch],
      );
      if (kind == 'post') {
        await db.delete(
          'feature_data',
          where: 'key IN ($slots)',
          whereArgs: [for (final id in batch) 'forum-reading/$id'],
        );
      }
      await _removeUnused(db, batch);
    }
  }

  Future<void> _removeUnused(DatabaseExecutor db, List<String> ids) async {
    if (ids.isEmpty) return;
    // Bind each ID once so 500 candidates fit even with a 999-variable limit.
    // A summary can be shared by any account or history kind.
    final values = List.filled(ids.length, '(?)').join(',');
    await db.rawDelete('''
      DELETE FROM feature_data WHERE key IN (
        WITH candidates(id) AS (VALUES $values)
        SELECT 'catalog-summary/' || id FROM candidates
        WHERE id NOT IN (
          SELECT id FROM history WHERE id IN (SELECT id FROM candidates)
          UNION ALL
          SELECT id FROM favorites WHERE id IN (SELECT id FROM candidates)
        )
      )
    ''', ids);
  }

  @override
  Future<void> removeHistories(String kind, List<String> ids) async {
    if (ids.isEmpty) return;
    await (await _db).transaction((db) => _removeRows(db, kind, ids));
  }

  @override
  Future<void> removeHistory(String kind, {String? id}) async {
    if (id != null) return removeHistories(kind, [id]);
    await (await _db).transaction((db) async {
      await db.delete('history', where: 'kind = ?', whereArgs: [kind]);
      await _pruneSummaries(db);
    });
  }

  Future<void> _createForumTables(Database db) async {
    await db.execute(
      'CREATE TABLE drafts (key TEXT PRIMARY KEY, data TEXT NOT NULL)',
    );
  }

  @override
  Future<String?> readDraft(String key) async {
    final rows = await (await _db).query(
      'drafts',
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['data'] as String;
  }

  @override
  Future<void> writeDraft(String key, String? data) async {
    final db = await _db;
    if (data == null) {
      await db.transaction((txn) async {
        await txn.delete('drafts', where: 'key = ?', whereArgs: [key]);
        await txn.delete(
          'feature_data',
          where: 'key = ?',
          whereArgs: ['forum-pending/$key'],
        );
      });
    } else {
      await db.insert('drafts', {
        'key': key,
        'data': data,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  @override
  Future<Set<String>> favorites({
    String owner = 'javbus:guest',
    ContentKind? kind,
  }) async => (await (await _db).query(
    'favorites',
    columns: ['id'],
    where: kind == null ? 'owner = ?' : 'owner = ? AND id >= ? AND id < ?',
    whereArgs: [
      owner,
      if (kind != null) ...[
        "${owner.startsWith('javdb:') ? 'javdb' : 'javbus'}:${kind.name}:",
        "${owner.startsWith('javdb:') ? 'javdb' : 'javbus'}:${kind.name};",
      ],
    ],
  )).map((row) => row['id']! as String).toSet();
  @override
  Future<void> setFavorite(
    String id,
    bool value, {
    String owner = 'javbus:guest',
    CatalogItem? summary,
    String? postFavoriteId,
  }) => _writeFavorites(
    owner,
    {id: value},
    {id: ?summary},
    postFavoriteId: postFavoriteId,
  );

  @override
  Future<void> observeFavorites(
    String owner,
    Map<String, bool> states,
    Map<String, CatalogItem> entities,
  ) => _writeFavorites(owner, states, entities);

  Future<void> _writeFavorites(
    String owner,
    Map<String, bool> states,
    Map<String, CatalogItem> entities, {
    String? postFavoriteId,
  }) async {
    if (states.isEmpty) return;
    await (await _db).transaction((db) async {
      final batch = db.batch();
      final removed = <String>[];
      for (final entry in states.entries) {
        final id = entry.key, value = entry.value;
        if (value) {
          batch.insert('favorites', {
            'owner': owner,
            'id': id,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          if (postFavoriteId != null) {
            batch.insert('feature_data', {
              'key': PostFavoriteId.key(owner, id),
              'data': PostFavoriteId.encode(owner, id, postFavoriteId),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        } else {
          batch.delete(
            'favorites',
            where: 'owner = ? AND id = ?',
            whereArgs: [owner, id],
          );
          batch.delete(
            'feature_data',
            where: 'key IN (?, ?)',
            whereArgs: [
              'favorite-time/$owner/$id',
              PostFavoriteId.key(owner, id),
            ],
          );
        }

        _saveSummary(batch, entities[id], favoriteOwner: value ? owner : null);
        if (!value) removed.add(id);
      }
      await batch.commit(noResult: true);
      for (var offset = 0; offset < removed.length; offset += 500) {
        await _removeUnused(
          db,
          removed.sublist(offset, (offset + 500).clamp(0, removed.length)),
        );
      }
    });
  }

  @override
  Future<void> replaceFavorites(
    ContentKind kind,
    List<CatalogItem> items, {
    required String owner,
    Map<String, String> postFavoriteIds = const {},
  }) async {
    final supplementary = owner.startsWith('javdb:user:');
    final prefix = '${supplementary ? 'javdb' : 'javbus'}:${kind.name}:';
    if ((!owner.startsWith('javbus:user:') && !supplementary) ||
        (supplementary &&
            !{ContentKind.movie, ContentKind.actress}.contains(kind)) ||
        items.any((i) => i.kind != kind || !i.id.startsWith(prefix))) {
      throw ArgumentError('Invalid favorite ownership');
    }
    await (await _db).transaction((db) async {
      await db.delete(
        'favorites',
        where: 'owner = ? AND substr(id, 1, ?) = ?',
        whereArgs: [owner, prefix.length, prefix],
      );
      final batch = db.batch();
      for (final base in [
        'favorite-time/$owner/',
        if (kind == ContentKind.post) PostFavoriteId.key(owner, ''),
      ]) {
        final start = '$base$prefix';
        batch.delete(
          'feature_data',
          where: 'key >= ? AND key < ?',
          whereArgs: [start, _prefixEnd(start)!],
        );
      }
      for (final item in items) {
        batch.insert('favorites', {
          'owner': owner,
          'id': item.id,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        final favid = postFavoriteIds[item.id];
        if (favid != null) {
          batch.insert('feature_data', {
            'key': PostFavoriteId.key(owner, item.id),
            'data': PostFavoriteId.encode(owner, item.id, favid),
          });
        }
        _saveSummary(batch, item, favoriteOwner: owner);
      }
      await batch.commit(noResult: true);
      await _pruneSummaries(db);
    });
  }

  void _saveSummary(
    Batch batch,
    CatalogItem? item, {
    String? favoriteOwner,
    bool skipUnchanged = false,
  }) {
    if (item == null || !item.isRemote) return;
    // Collection dates belong to an account, never to a shared content summary.
    if (favoriteOwner != null && item.collectedAt != null) {
      batch.insert('feature_data', {
        'key': 'favorite-time/$favoriteOwner/${item.id}',
        'data': item.collectedAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    final values = <String, Object?>{
      'key': 'catalog-summary/${item.id}',
      'data': jsonEncode({
        'title': item.title,
        'subtitle': item.subtitle,
        'releaseDate': item.releaseDate,
        'movieCode': item.movieCode,
        'movieSource': item.movieSource?.name,
        'resourceTags': item.resourceTags,
        'page': item.pageUrl,
        'cover': item.coverUrl,
        'board': item.board?.id,
        if (item.isRemotePost) ...{
          'authorId': ?item.authorId,
          'authorAvatarUrl': ?item.authorAvatarUrl,
          'views': ?item.postViews,
        },
      }),
    };
    // The favorites page has no byline. Keep a richer history summary intact.
    if (item.isRemotePost && item.subtitle == '站内帖子收藏') {
      batch.insert(
        'feature_data',
        values,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    } else if (skipUnchanged) {
      // Revisit timestamps must advance, but identical JSON needs no rewrite.
      // Compare in SQLite so other readers and backup restores remain visible.
      batch.execute(
        'INSERT OR REPLACE INTO feature_data (key, data) '
        'SELECT k, v FROM (SELECT ? AS k, ? AS v) '
        'WHERE NOT EXISTS (SELECT 1 FROM feature_data WHERE key = k AND data = v)',
        [values['key'], values['data']],
      );
    } else {
      batch.insert(
        'feature_data',
        values,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<void> _pruneSummaries(DatabaseExecutor db) async {
    await db.execute(
      "DELETE FROM feature_data WHERE substr(key, 1, 16) = 'catalog-summary/' AND substr(key, 17) NOT IN (SELECT id FROM history UNION ALL SELECT id FROM favorites)",
    );
    await db.execute(
      "DELETE FROM feature_data WHERE substr(key, 1, 14) = 'forum-reading/' AND substr(key, 15) NOT IN (SELECT id FROM history WHERE kind = 'post')",
    );
  }

  @override
  Future<LocalBackupSnapshot> backupSnapshot() async =>
      (await _db).transaction((db) async {
        final records = await db.query('feature_data');
        final drafts = await db.query('drafts');
        final favorites = <String, Set<String>>{};
        final history = <String, Map<String, int>>{};
        for (final row in await db.query('favorites')) {
          favorites
              .putIfAbsent(row['owner']! as String, () => {})
              .add(row['id']! as String);
        }
        for (final row in await db.query('history')) {
          history.putIfAbsent(
            row['kind']! as String,
            () => {},
          )[row['id']! as String] = row['visited']! as int;
        }
        return LocalBackupSnapshot(
          records: {
            for (final r in records) r['key']! as String: r['data']! as String,
          },
          drafts: {
            for (final r in drafts) r['key']! as String: r['data']! as String,
          },
          favorites: favorites,
          history: history,
        );
      });

  // Each text comparison binds two parameters. Leave room below the 999
  // variable limit and send unusually large indexes in a batch of their own.
  Iterable<List<String>> _restoreChunks(
    Iterable<String> keys, {
    int Function(String)? valueLength,
  }) sync* {
    var chunk = <String>[];
    var length = 0;
    for (final key in keys) {
      final size = key.length + (valueLength?.call(key) ?? 0);
      if (chunk.isNotEmpty &&
          (chunk.length == 400 || length + size > 256 * 1024)) {
        yield chunk;
        chunk = <String>[];
        length = 0;
      }
      chunk.add(key);
      length += size;
    }
    if (chunk.isNotEmpty) yield chunk;
  }

  @override
  Future<LocalBackupMerge> mergeBackup(LocalBackupSnapshot snapshot) async =>
      (await _db).transaction((db) async {
        var added = 0, duplicates = 0, conflicts = 0;

        Future<void> mergeValues(
          String table,
          Iterable<String> keys,
          String Function(String) value, {
          String? Function(String)? expected,
        }) async {
          final chunks = _restoreChunks(
            keys,
            valueLength: (key) =>
                value(key).length + (expected?.call(key)?.length ?? 0),
          );
          for (final chunk in chunks) {
            // Compare in SQLite. Never transfer a batch of old draft or index
            // bodies back to Dart. Absence is distinct from a mismatched value.
            final slots = List.filled(chunk.length, '(?,?)').join(',');
            final rows = await db.rawQuery(
              '''
              WITH incoming(k, v) AS (VALUES $slots)
              SELECT k, stored.data IS v AS same
              FROM incoming JOIN $table AS stored ON stored.key = k
            ''',
              [
                for (final key in chunk) ...[key, (expected ?? value)(key)],
              ],
            );
            final matches = {
              for (final row in rows) row['k'] as String: row['same'] == 1,
            };
            final batch = db.batch();
            for (final key in chunk) {
              final same = matches[key];
              if (expected != null) {
                final unchanged = same ?? (expected(key) == null);
                if (!unchanged) {
                  throw StateError('本机记录在恢复期间发生变化，请重试');
                }
                batch.insert(table, {
                  'key': key,
                  'data': value(key),
                }, conflictAlgorithm: ConflictAlgorithm.replace);
              } else if (same == null) {
                batch.insert(table, {'key': key, 'data': value(key)});
                added++;
              } else if (same) {
                duplicates++;
              } else {
                conflicts++;
                if (snapshot.preferBackup) {
                  batch.update(
                    table,
                    {'data': value(key)},
                    where: 'key = ?',
                    whereArgs: [key],
                  );
                }
              }
            }
            if (batch.length > 0) await batch.commit(noResult: true);
          }
        }

        Future<void> mergeIds(
          String table,
          String column,
          String group,
          Iterable<String> ids, {
          Map<String, int>? times,
        }) async {
          for (final chunk in _restoreChunks(ids)) {
            final slots = List.filled(chunk.length, '?').join(',');
            final rows = await db.query(
              table,
              columns: ['id'],
              where: '$column = ? AND id IN ($slots)',
              whereArgs: [group, ...chunk],
            );
            final existing = {for (final row in rows) row['id'] as String};
            duplicates += existing.length;
            final batch = db.batch();
            for (final id in chunk) {
              if (existing.contains(id)) continue;
              batch.insert(table, {
                column: group,
                'id': id,
                if (times != null) 'visited': times[id]!,
              });
              added++;
            }
            if (batch.length > 0) await batch.commit(noResult: true);
          }
        }

        // The ordinary record pass must see the merged indexes, even when a
        // replacement and a record have the same key.
        final replacements = snapshot.replacements;
        await mergeValues(
          'feature_data',
          replacements.keys,
          (key) => replacements[key]!.after,
          expected: (key) => replacements[key]!.before,
        );
        await mergeValues(
          'feature_data',
          snapshot.records.keys,
          (key) => snapshot.records[key]!,
        );
        await mergeValues(
          'drafts',
          snapshot.drafts.keys,
          (key) => snapshot.drafts[key]!,
        );
        for (final owner in snapshot.favorites.entries) {
          await mergeIds('favorites', 'owner', owner.key, owner.value);
        }
        for (final kind in snapshot.history.entries) {
          await mergeIds(
            'history',
            'kind',
            kind.key,
            kind.value.keys,
            times: kind.value,
          );
        }
        return LocalBackupMerge(added, duplicates, conflicts);
      });
}
