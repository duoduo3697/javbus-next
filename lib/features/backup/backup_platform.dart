import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backup_models.dart';

final backupPlatformProvider = Provider((ref) => const BackupPlatform());

class BackupPlatform {
  const BackupPlatform();
  static const channel = MethodChannel('io.github.jnext/backup');
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? args,
  ]) async => Map<String, dynamic>.from(
    (await channel.invokeMapMethod<String, dynamic>(method, args))!,
  );
  Future<Map<String, dynamic>> workspace() => call('workspace');
  Future<Map<String, dynamic>?> pickFolder() async =>
      (await channel.invokeMapMethod<String, dynamic>('pickFolder'))
          ?.cast<String, dynamic>();
  Future<Map<String, dynamic>?> pickBackup({String? cancel}) async =>
      (await channel.invokeMapMethod<String, dynamic>('pickBackup', {
        'cancel': cancel,
      }))?.cast<String, dynamic>();
  Future<Map<String, dynamic>> openMedia(
    String directory,
    String file, {
    String? cancel,
  }) => call('openMedia', {
    'directory': directory,
    'file': file,
    'cancel': cancel,
  });
  Future<bool> mediaAvailable(String directory, String file) async =>
      (await call('probeMedia', {
        'directory': directory,
        'file': file,
      }))['available'] ==
      true;
  Future<void> closeMedia(String lease) =>
      channel.invokeMethod('closeMedia', lease);
  Future<String?> acquire() => channel.invokeMethod<String>('acquire');
  Future<void> release(String lease) => channel.invokeMethod('release', lease);
  Future<Map<String, dynamic>> readExisting(
    BackupPlan plan, {
    String? cancel,
  }) => call('readExisting', {
    'plan': plan.id,
    'file': plan.lastFile,
    'folder': plan.folder,
    'cancel': cancel,
  });
  Future<Map<String, dynamic>> publish(
    BackupPlan plan,
    String path,
    String hash,
    String cancel,
  ) => call('publish', {
    'plan': plan.id,
    'folder': plan.folder,
    'path': path,
    'name': plan.name,
    'update': plan.update,
    'previous': plan.update ? plan.lastFile : null,
    'sha256': hash,
    'cancel': cancel,
  });
  Future<Map<String, dynamic>> status(
    String plan,
    Map<String, dynamic> row,
  ) async {
    try {
      return await call('fileStatus', {'plan': plan, ...row});
    } catch (_) {
      return {'state': 'unknown'};
    }
  }

  Future<void> removeOwned(String plan, String token) =>
      channel.invokeMethod('removeOwned', {'plan': plan, 'file': token});
  Future<void> recoverPublications(Map<String, String?> latest) =>
      channel.invokeMethod('recoverPublications', latest);
  Future<void> commitPublication(String plan, String file) =>
      channel.invokeMethod('commitPublication', {'plan': plan, 'file': file});
  Future<void> recoverRestores(List<String> committed) =>
      channel.invokeMethod('recoverRestores', committed);
  Future<Map<String, dynamic>> beginRestore(String folder, String name) =>
      call('beginRestore', {'folder': folder, 'name': name});
  Future<Map<String, dynamic>> restoreVideo(
    Map<String, dynamic> group,
    String path,
    String name,
    String hash,
    String cancel,
  ) => call('restoreVideo', {
    'group': group,
    'path': path,
    'name': name,
    'sha256': hash,
    'cancel': cancel,
  });
  Future<void> rollbackRestore(Map<String, dynamic> group) =>
      channel.invokeMethod('rollbackRestore', group);
  Future<void> finishRestore(Map<String, dynamic> group) =>
      channel.invokeMethod('finishRestore', group);
  Future<void> schedule(List<BackupPlan> plans) =>
      channel.invokeMethod('schedule', {
        'plans': [
          for (final p in plans)
            if (p.automatic)
              {
                'id': p.id,
                'at':
                    (DateTime.tryParse(p.scheduledAt ?? '') ??
                            p.next(DateTime.now()))
                        .millisecondsSinceEpoch,
                'charging': p.charging,
              },
        ],
      });
}
