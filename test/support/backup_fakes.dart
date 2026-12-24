import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jnext/features/backup/backup_models.dart';
import 'package:jnext/features/backup/backup_platform.dart';
import 'package:jnext/shared/data/local_backup_store.dart';

import '../support.dart';

class MemoryBackupStore extends MemoryStore implements LocalBackupStore {
  bool failMerge = false;
  int snapshots = 0;
  int imageReads = 0;
  @override
  Future<Map<String, String>> records(String prefix) {
    if (prefix.startsWith('saved-images/')) imageReads++;
    return super.records(prefix);
  }

  final timestamps = <String, Map<String, int>>{};
  @override
  Future<LocalBackupSnapshot> backupSnapshot() async {
    snapshots++;
    return LocalBackupSnapshot(
      records: {...values},
      drafts: {...drafts},
      favorites: {
        'javbus:guest': {...saved},
        for (final e in owners.entries) e.key: {...e.value},
      },
      history: {
        for (final e in timestamps.entries) e.key: {...e.value},
      },
    );
  }

  @override
  Future<LocalBackupMerge> mergeBackup(LocalBackupSnapshot snapshot) async {
    if (failMerge) throw StateError('injected transaction failure');
    for (final e in snapshot.replacements.entries) {
      if (values[e.key] != e.value.before) {
        throw StateError('concurrent update');
      }
    }
    var added = 0, duplicates = 0, conflicts = 0;
    void merge(Map<String, String> target, Map<String, String> source) {
      for (final e in source.entries) {
        if (target.containsKey(e.key)) {
          if (target[e.key] == e.value) {
            duplicates++;
          } else {
            conflicts++;
            if (snapshot.preferBackup) target[e.key] = e.value;
          }
        } else {
          target[e.key] = e.value;
          added++;
        }
      }
    }

    for (final e in snapshot.replacements.entries) {
      values[e.key] = e.value.after;
    }
    merge(values, snapshot.records);
    merge(drafts, snapshot.drafts);
    for (final e in snapshot.favorites.entries) {
      for (final id in e.value) {
        if (savedFor(e.key).add(id)) {
          added++;
        } else {
          duplicates++;
        }
      }
    }
    for (final e in snapshot.history.entries) {
      for (final row in e.value.entries) {
        final kind = timestamps.putIfAbsent(e.key, () => {});
        if (kind.containsKey(row.key)) {
          duplicates++;
        } else {
          kind[row.key] = row.value;
          added++;
        }
      }
    }
    return LocalBackupMerge(added, duplicates, conflicts);
  }
}

class FileBackupPlatform extends BackupPlatform {
  FileBackupPlatform(this.root);
  final Directory root;
  bool background = false;
  bool locked = false, failSchedule = false, failPublish = false;
  final sources = <String, String>{};
  final outputs = <String, String>{};
  final openLeases = <String>{};
  final restoreGroups = <String, Directory>{};
  List<BackupPlan> scheduled = [];
  String? selectedInput;
  @override
  Future<Map<String, dynamic>> workspace() async => {
    'path': root.path,
    'imagesPath': '${root.path}/images',
    'freeBytes': 1024 * 1024 * 1024,
    'automatic': true,
    'background': background,
  };
  @override
  Future<String?> acquire() async {
    if (locked) return null;
    locked = true;
    return 'lease';
  }

  @override
  Future<void> release(String lease) async {
    locked = false;
  }

  @override
  Future<Map<String, dynamic>> openMedia(
    String directory,
    String file, {
    String? cancel,
  }) async {
    final path = sources[jsonEncode([directory, file])];
    if (path == null || !File(path).existsSync()) {
      throw const BackupFailure('媒体无法读取');
    }
    final lease = backupId();
    openLeases.add(lease);
    return {'path': path, 'lease': lease, 'bytes': File(path).lengthSync()};
  }

  @override
  Future<bool> mediaAvailable(String directory, String file) async {
    final path = sources[jsonEncode([directory, file])];
    return path != null && File(path).existsSync();
  }

  @override
  Future<void> closeMedia(String lease) async {
    openLeases.remove(lease);
  }

  @override
  Future<Map<String, dynamic>> status(
    String plan,
    Map<String, dynamic> row,
  ) async {
    final f = File(row['file'] as String);
    return {
      'state': !f.existsSync()
          ? 'missing'
          : f.lengthSync() != row['bytes']
          ? 'changed'
          : 'ready',
    };
  }

  @override
  Future<Map<String, dynamic>> readExisting(
    BackupPlan plan, {
    String? cancel,
  }) async {
    final file = await File(plan.lastFile!)
        .copy('${root.path}/input-${backupId()}.jnext');
    return {'path': file.path, 'bytes': await file.length()};
  }

  @override
  Future<Map<String, dynamic>> publish(
    BackupPlan plan,
    String path,
    String hash,
    String cancel,
  ) async {
    if (failPublish) throw const BackupFailure('injected publish failure');
    if ((await sha256.bind(File(path).openRead()).first).toString() != hash) {
      throw StateError('hash mismatch');
    }
    final folder = Directory('${root.path}/outputs')..createSync();
    final out = await File(path).copy('${folder.path}/${backupId()}.jnext');
    outputs[out.path] = plan.id;
    return {
      'file': out.path,
      'name': out.path.split('/').last,
      'bytes': await out.length(),
      'warning': '',
    };
  }

  @override
  Future<void> recoverPublications(Map<String, String?> latest) async {}
  @override
  Future<void> commitPublication(String plan, String file) async {}
  @override
  Future<void> recoverRestores(List<String> committed) async {}
  @override
  Future<void> schedule(List<BackupPlan> plans) async {
    if (failSchedule) throw StateError('injected scheduler failure');
    scheduled = [...plans];
  }

  @override
  Future<void> removeOwned(String plan, String token) async {
    if (outputs[token] != plan) throw StateError('not owned');
    await File(token).delete();
    outputs.remove(token);
  }

  @override
  Future<Map<String, dynamic>?> pickBackup({String? cancel}) async {
    if (selectedInput == null) return null;
    final file = await File(selectedInput!)
        .copy('${root.path}/input-${backupId()}.jnext');
    return {
      'path': file.path,
      'bytes': await file.length(),
      'name': 'fixture.jnext',
    };
  }

  @override
  Future<Map<String, dynamic>> beginRestore(String folder, String name) async {
    final id = backupId();
    final dir = await Directory('${root.path}/restored-$id').create();
    restoreGroups[id] = dir;
    return {'token': 'restored:$id', 'directory': id, 'name': '恢复的影片'};
  }

  @override
  Future<Map<String, dynamic>> restoreVideo(
    Map<String, dynamic> group,
    String path,
    String name,
    String hash,
    String cancel,
  ) async {
    final dir = restoreGroups[group['directory']]!;
    final copied = await File(path).copy('${dir.path}/$name');
    if ((await sha256.bind(copied.openRead()).first).toString() != hash) {
      throw StateError('restored hash mismatch');
    }
    sources[jsonEncode([group['token'], copied.path])] = copied.path;
    return {
      'directory': group['token'],
      'file': copied.path,
      'name': name,
      'bytes': await copied.length(),
    };
  }

  @override
  Future<void> rollbackRestore(Map<String, dynamic> group) async {
    final dir = restoreGroups.remove(group['directory']);
    if (dir != null && await dir.exists()) await dir.delete(recursive: true);
  }

  @override
  Future<void> finishRestore(Map<String, dynamic> group) async {
    restoreGroups.remove(group['directory']);
  }
}
