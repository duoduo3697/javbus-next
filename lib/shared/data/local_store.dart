import 'package:sqflite/sqflite.dart';

import 'dart:convert';

import 'catalog.dart';
import 'local_backup_store.dart';

abstract interface class LocalStore {
  Future<Set<String>> favorites({String owner = 'javbus:guest'});
  Future<void> setFavorite(
    String id,
    bool value, {
    String owner = 'javbus:guest',
    CatalogItem? summary,
  });
  Future<void> replaceFavorites(
    ContentKind kind,
    List<CatalogItem> items, {
    required String owner,
  });
  Future<String?> readRecord(String key);
  Future<Map<String, String>> readRecords(Iterable<String> keys);
  Future<Map<String, String>> records(String prefix);
  Future<void> writeRecord(String key, String? data);
  Future<Map<String, String>> listDrafts(String prefix);
  Future<List<String>> history(String kind);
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
  Future<Map<String, String>> _prefixed(String table, String prefix) async {
    final end = switch (prefix) {
      _ when prefix.endsWith('/') =>
        '${prefix.substring(0, prefix.length - 1)}0',
      _ when prefix.endsWith(':') =>
        '${prefix.substring(0, prefix.length - 1)};',
      _ => null,
    };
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
      orderBy: 'visited DESC',
      limit: 500,
    ))
      row['id']! as String: DateTime.fromMicrosecondsSinceEpoch(
        row['visited']! as int,
      ),
  };
  @override
  Future<void> visit(String id, String kind, {CatalogItem? summary}) async {
    await (await _db).transaction((db) async {
      await _saveSummary(db, summary);
      await db.insert('history', {
        'id': id,
        'kind': kind,
        'visited': DateTime.now().microsecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await db.rawDelete(
        'DELETE FROM history WHERE kind = ? AND id NOT IN (SELECT id FROM history WHERE kind = ? ORDER BY visited DESC, rowid DESC LIMIT 500)',
        [kind, kind],
      );
      await _pruneSummaries(db);
    });
  }

  @override
  Future<void> removeHistory(String kind, {String? id}) async {
    await (await _db).transaction((db) async {
      await db.delete(
        'history',
        where: id == null ? 'kind = ?' : 'kind = ? AND id = ?',
        whereArgs: [kind, ?id],
      );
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
  Future<Set<String>> favorites({String owner = 'javbus:guest'}) async =>
      (await (await _db).query(
        'favorites',
        columns: ['id'],
        where: 'owner = ?',
        whereArgs: [owner],
      )).map((row) => row['id']! as String).toSet();
  @override
  Future<void> setFavorite(
    String id,
    bool value, {
    String owner = 'javbus:guest',
    CatalogItem? summary,
  }) async {
    await (await _db).transaction((db) async {
      if (value) {
        await db.insert('favorites', {
          'owner': owner,
          'id': id,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      } else {
        await db.delete(
          'favorites',
          where: 'owner = ? AND id = ?',
          whereArgs: [owner, id],
        );
        await db.delete(
          'feature_data',
          where: 'key = ?',
          whereArgs: ['favorite-time/$owner/$id'],
        );
      }
      await _saveSummary(db, summary, favoriteOwner: value ? owner : null);
      await _pruneSummaries(db);
    });
  }

  @override
  Future<void> replaceFavorites(
    ContentKind kind,
    List<CatalogItem> items, {
    required String owner,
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
      final timePrefix = 'favorite-time/$owner/$prefix';
      batch.delete(
        'feature_data',
        where: 'substr(key, 1, ?) = ?',
        whereArgs: [timePrefix.length, timePrefix],
      );
      for (final item in items) {
        batch.insert('favorites', {
          'owner': owner,
          'id': item.id,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await _saveSummary(db, item, batch: batch, favoriteOwner: owner);
      }
      await batch.commit(noResult: true);
      await _pruneSummaries(db);
    });
  }

  Future<void> _saveSummary(
    DatabaseExecutor db,
    CatalogItem? item, {
    Batch? batch,
    String? favoriteOwner,
  }) async {
    if (item == null || !item.isRemote) return;
    // Collection dates belong to an account, never to a shared content summary.
    if (favoriteOwner != null && item.collectedAt != null) {
      final values = <String, Object?>{
        'key': 'favorite-time/$favoriteOwner/${item.id}',
        'data': item.collectedAt,
      };
      if (batch != null) {
        batch.insert(
          'feature_data',
          values,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else {
        await db.insert(
          'feature_data',
          values,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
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
      }),
    };
    if (batch != null) {
      batch.insert(
        'feature_data',
        values,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } else {
      await db.insert(
        'feature_data',
        values,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<void> _pruneSummaries(DatabaseExecutor db) async {
    await db.execute(
      "DELETE FROM feature_data WHERE substr(key, 1, 16) = 'catalog-summary/' AND substr(key, 17) NOT IN (SELECT id FROM history UNION SELECT id FROM favorites)",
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

  @override
  Future<LocalBackupMerge> mergeBackup(LocalBackupSnapshot snapshot) async =>
      (await _db).transaction((db) async {
        var added = 0, duplicates = 0, conflicts = 0;
        for (final e in snapshot.replacements.entries) {
          final old = await db.query(
            'feature_data',
            columns: ['data'],
            where: 'key = ?',
            whereArgs: [e.key],
          );
          if (old.firstOrNull?['data'] != e.value.before) {
            throw StateError('本机记录在恢复期间发生变化，请重试');
          }
          await db.insert('feature_data', {
            'key': e.key,
            'data': e.value.after,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        Future<void> mergeValues(
          String table,
          Map<String, String> values,
        ) async {
          for (final entry in values.entries) {
            final old = await db.query(
              table,
              columns: ['data'],
              where: 'key = ?',
              whereArgs: [entry.key],
            );
            if (old.isNotEmpty) {
              if (old.single['data'] == entry.value) {
                duplicates++;
              } else {
                conflicts++;
                if (snapshot.preferBackup) {
                  await db.update(
                    table,
                    {'data': entry.value},
                    where: 'key = ?',
                    whereArgs: [entry.key],
                  );
                }
              }
              continue;
            }
            await db.insert(table, {'key': entry.key, 'data': entry.value});
            added++;
          }
        }

        await mergeValues('feature_data', snapshot.records);
        await mergeValues('drafts', snapshot.drafts);
        for (final owner in snapshot.favorites.entries) {
          for (final id in owner.value) {
            final old = await db.query(
              'favorites',
              where: 'owner = ? AND id = ?',
              whereArgs: [owner.key, id],
            );
            if (old.isNotEmpty) {
              duplicates++;
              continue;
            }
            await db.insert('favorites', {'owner': owner.key, 'id': id});
            added++;
          }
        }
        for (final kind in snapshot.history.entries) {
          for (final entry in kind.value.entries) {
            final old = await db.query(
              'history',
              where: 'kind = ? AND id = ?',
              whereArgs: [kind.key, entry.key],
            );
            if (old.isNotEmpty) {
              duplicates++;
              continue;
            }
            await db.insert('history', {
              'kind': kind.key,
              'id': entry.key,
              'visited': entry.value,
            });
            added++;
          }
        }
        return LocalBackupMerge(added, duplicates, conflicts);
      });
}
