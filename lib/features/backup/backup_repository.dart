import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/local_backup_store.dart';
import '../../shared/data/bounded_reads.dart';
import '../../shared/state/app_state.dart';
import '../forum/saved_images_repository.dart';
import '../local_media/local_media_repository.dart';
import 'backup_archive.dart';
import 'backup_data.dart';
import 'backup_models.dart';
import 'backup_platform.dart';
part 'backup_files.dart';
part 'backup_preview.dart';

final backupRepositoryProvider = Provider((ref) {
  final repository = BackupRepository(
    BackupData(
      ref.read(localStoreProvider),
      ref.read(preferencesProvider),
      ref.read(backupPlatformProvider),
      ref.read(savedImagesRepositoryProvider),
    ),
    ref.read(backupPlatformProvider),
  );
  ref.onDispose(repository.dispose);
  return repository;
});

final importedBackupPendingProvider = FutureProvider.autoDispose
    .family<Map<String, String>, String>(
      (ref, owner) => ref
          .read(localStoreProvider)
          .records('backup/imported-pending/${backupScope(owner)}/'),
    );

class BackupActivity {
  const BackupActivity({
    this.busy = false,
    this.progress = 0,
    this.message = '',
    this.result,
    this.error,
  });
  final bool busy;
  final double progress;
  final String message;
  final Map<String, dynamic>? result;
  final String? error;
}

class BackupRepository extends ChangeNotifier {
  BackupRepository(this.data, this.platform);
  final BackupData data;
  final BackupPlatform platform;
  BackupActivity activity = const BackupActivity();
  List<BackupPlan> plans = [];
  List<BackupPlan> retired = [];
  String? _cancel, _selected, selectedName;
  Directory? _task;
  bool _disposed = false;
  bool automaticSupported = false;
  bool get busy => activity.busy;
  void _state(BackupActivity value) {
    activity = value;
    if (!_disposed) notifyListeners();
  }

  void _progress(double n, String message) =>
      _state(BackupActivity(busy: true, progress: n, message: message));
  void _check() => checkBackupCancelled(_cancel);

  Future<void> load() => _load();
  Future<void> _load({Map<String, dynamic>? workspace}) async {
    final rows = await data.store.records('backup/plan/');
    plans = rows.values.map((v) => BackupPlan.fromJson(jsonDecode(v))).toList();
    retired = (await data.store.records('backup/detached/')).values
        .map((v) => BackupPlan.fromJson(jsonDecode(v)))
        .where((p) => !plans.any((a) => a.id == p.id))
        .toList();
    plans.sort((a, b) => a.name.compareTo(b.name));
    final info = workspace ?? await platform.workspace();
    automaticSupported = info['automatic'] == true;
    if (!_disposed) notifyListeners();
  }

  /// A new foreground session may reclaim its abandoned picker copies. A
  /// headless job must preserve the input retained by a live restore preview.
  Future<void> initializeForeground() async {
    if (busy) {
      await load();
      return;
    }
    final lease = await platform.acquire();
    Map<String, dynamic>? info;
    if (lease != null) {
      try {
        info = await platform.workspace();
        await _cleanupInputs(
          Directory(info['path'] as String),
          cleanSelections: info['background'] != true,
        );
      } finally {
        await platform.release(lease);
      }
    }
    await _load(workspace: info);
  }

  Future<T> _configure<T>(
    Future<T> Function() operation, {
    bool reload = true,
  }) async {
    if (busy) throw const BackupFailure('备份任务进行中，请完成后再修改方案');
    final lease = await platform.acquire();
    if (lease == null) throw const BackupFailure('另一个备份任务正在执行，请完成后再修改方案');
    try {
      if (reload) await load();
      return await operation();
    } finally {
      await platform.release(lease);
    }
  }

  Future<void> savePlan(BackupPlan plan) => _configure(() async {
    if (busy) throw const BackupFailure('备份任务进行中，请完成后再修改方案');
    if (plan.name.trim().isEmpty ||
        plan.name.runes.length > 40 ||
        plan.modules.isEmpty ||
        plan.owners.isEmpty ||
        plan.folder.isEmpty) {
      throw const BackupFailure('请填写方案名称、选择备份内容与目标目录');
    }
    if (plan.owners.any((v) => !validBackupOwner(v)) ||
        plan.modules.any((v) => !backupModules.containsKey(v))) {
      throw const BackupFailure('备份范围无效');
    }
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(plan.id) ||
        !const {'daily', 'weekly', 'monthly'}.contains(plan.frequency) ||
        plan.hour < 0 ||
        plan.hour > 23 ||
        plan.minute < 0 ||
        plan.minute > 59 ||
        plan.weekday < 1 ||
        plan.weekday > 7 ||
        plan.day < 1 ||
        plan.day > 28 ||
        plan.keep < 0 ||
        plan.keep > 100 ||
        plan.owners.toSet().length != plan.owners.length ||
        plan.modules.toSet().length != plan.modules.length) {
      throw const BackupFailure('备份方案配置无效');
    }
    if (plans.length >= 20 && !plans.any((p) => p.id == plan.id)) {
      throw const BackupFailure('最多保存 20 个备份方案');
    }
    if (plan.modules.contains('local_media') &&
        !plan.owners.contains('device')) {
      throw const BackupFailure('本地影片需要选择“本机”范围');
    }
    if (plan.automatic && !automaticSupported) {
      throw const BackupFailure('当前系统未开放自动备份，请使用手动备份');
    }
    if (plans.any(
      (p) =>
          p.id != plan.id &&
          p.folder == plan.folder &&
          ((plan.lastFile != null && p.lastFile == plan.lastFile) ||
              (p.update && plan.update && p.name.trim() == plan.name.trim())),
    )) {
      throw const BackupFailure('另一个方案已使用此备份目标，请修改名称或目录');
    }
    final key = 'backup/plan/${plan.id}',
        previous = await data.store.readRecord(key);
    final old = previous == null
        ? null
        : BackupPlan.fromJson(jsonDecode(previous));
    if (old != null) {
      plan = plan.change({
        'lastFile': old.folder == plan.folder && old.update == plan.update
            ? old.lastFile
            : null,
        'lastRun': old.lastRun,
        'status': old.status,
        'files': old.files,
      });
    }
    final changedSchedule =
        old == null ||
        !old.automatic ||
        [
          'frequency',
          'weekday',
          'day',
          'hour',
          'minute',
          'charging',
        ].any((key) => old.toJson()[key] != plan.toJson()[key]);
    plan = plan.change({
      'scheduledAt': plan.automatic
          ? changedSchedule
                ? plan.next(DateTime.now()).toUtc().toIso8601String()
                : old.scheduledAt
          : null,
    });
    await data.store.writeRecord(key, jsonEncode(plan.toJson()));
    try {
      await load();
      await platform.schedule(plans);
    } catch (_) {
      await data.store.writeRecord(key, previous);
      await load();
      try {
        await platform.schedule(plans);
      } catch (_) {
        /* The persisted configuration remains authoritative. */
      }
      rethrow;
    }
  });

  Future<void> removePlan(BackupPlan plan) => _configure(() async {
    if (busy) throw const BackupFailure('请等待当前任务完成');
    final key = 'backup/plan/${plan.id}';
    final previous = await data.store.readRecord(key);
    if (previous == null) return;
    final saved = BackupPlan.fromJson(jsonDecode(previous));
    if (saved.files.isNotEmpty) {
      await data.store.writeRecord(
        'backup/detached/${plan.id}',
        jsonEncode(saved.change({'automatic': false}).toJson()),
      );
    }
    await data.store.writeRecord(key, null);
    try {
      await load();
      await platform.schedule(plans);
    } catch (_) {
      await data.store.writeRecord(key, previous);
      await load();
      try {
        await platform.schedule(plans);
      } catch (_) {
        /* Retry when reopening settings. */
      }
      rethrow;
    }
  });

  Future<void> cancel() async {
    if (_cancel != null) {
      await File(_cancel!).writeAsString('cancel', flush: true);
    }
  }

  Future<T> _exclusive<T>(
    Future<T> Function(Map<String, dynamic>) operation,
  ) async {
    if (busy) throw const BackupFailure('已有备份任务正在进行');
    _state(const BackupActivity(busy: true, message: '正在准备'));
    String? lease;
    try {
      lease = await platform.acquire();
      if (lease == null) throw const BackupFailure('另一个备份任务正在执行，请稍后再试');
      final info = await platform.workspace();
      final root = Directory(info['path'] as String);
      await _recover(root, cleanSelections: info['background'] != true);
      _task = await Directory('${root.path}/task-${backupId()}').create();
      _cancel = '${_task!.path}/cancel';
      return await operation(info);
    } catch (error) {
      final message = _cancel != null && File(_cancel!).existsSync()
          ? '任务已取消'
          : error is BackupFailure
          ? error.message
          : error is PlatformException && (error.message?.isNotEmpty ?? false)
          ? error.message!
          : '操作未完成，请检查空间与目录授权后重试';
      _state(BackupActivity(error: message));
      throw BackupFailure(message);
    } finally {
      _cancel = null;
      if (_task != null &&
          await _task!.exists() &&
          !await File('${_task!.path}/restore-journal.json').exists()) {
        await _task!.delete(recursive: true);
      }
      _task = null;
      if (lease != null) await platform.release(lease);
      if (activity.busy) _state(const BackupActivity());
    }
  }

  Future<void> _recover(Directory root, {bool cleanSelections = true}) async {
    final savedPlans = await data.store.records('backup/plan/');
    await platform.recoverPublications({
      for (final value in savedPlans.values)
        BackupPlan.fromJson(jsonDecode(value)).id:
            (BackupPlan.fromJson(jsonDecode(value)).lastFile ??
            BackupPlan.fromJson(jsonDecode(value)).files.lastOrNull?['file']
                as String?),
    });
    // The global native lock is held. Only directories created by this feature
    // are inspected, never the activation cache or another checkout/device.
    for (final entity in root.listSync(followLinks: false)) {
      if (entity is! Directory ||
          !RegExp(r'^task-[a-f0-9]{32}$')
              .hasMatch(entity.path.split('/').last)) {
        continue;
      }
      final journal = File('${entity.path}/restore-journal.json');
      if (await journal.exists()) {
        final j = backupMap(jsonDecode(await journal.readAsString()));
        final committed =
            await data.store.readRecord('backup/restore-commit/${j['id']}') !=
            null;
        await _resolveReplacements(
          (j['replaced'] as List? ?? []).cast<String>(),
          j['id'] as String,
          committed,
        );
        if (!committed) {
          await _rollbackImages((j['images'] as List).cast<String>());
        }
        if (j['group'] case final Map group) {
          if (committed) {
            await platform.finishRestore(group.cast<String, dynamic>());
          } else {
            await platform.rollbackRestore(group.cast<String, dynamic>());
          }
        }
      }
      await entity.delete(recursive: true);
    }
    final commits = await data.store.records('backup/restore-commit/');
    await platform.recoverRestores(
      commits.keys
          .map((k) => k.substring('backup/restore-commit/'.length))
          .toList(),
    );
    for (final key in commits.keys) {
      await data.store.writeRecord(key, null);
    }
    await _cleanupInputs(root, cleanSelections: cleanSelections);
  }

  Future<void> _cleanupInputs(
    Directory root, {
    required bool cleanSelections,
  }) async {
    for (final file in root.listSync(followLinks: false).whereType<File>()) {
      if (((RegExp(r'^input-.*\.jnext$').hasMatch(file.path.split('/').last) ||
              RegExp(r'^source-[a-f0-9-]+$')
                  .hasMatch(file.path.split('/').last)) ||
          (cleanSelections &&
              file.path != _selected &&
              RegExp(r'^selected-[a-f0-9]{32}\.jnext$')
                  .hasMatch(file.path.split('/').last)))) {
        await file.delete();
      }
    }
  }

  Future<void> _resolveReplacements(
    List<String> names,
    String task,
    bool committed,
  ) async {
    if (names.isEmpty) return;
    final root = (await data.images.directory()).path;
    for (final path in names) {
      if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(task) ||
          !path.startsWith('$root/') ||
          !RegExp(r'^[A-Za-z0-9_-]+/[a-f0-9]{32}\.(png|jpg|gif|webp|bmp)$')
              .hasMatch(path.substring(root.length + 1))) {
        throw const BackupFailure('图片恢复路径无效');
      }
      final old = File('$path.previous-$task');
      if (await old.exists()) {
        if (committed) {
          await old.delete();
        } else {
          await old.rename(path);
        }
      }
    }
  }

  Future<void> _rollbackImages(List<String> names) async {
    final root = (await data.images.directory()).absolute.path;
    for (final name in names) {
      final file = File(name).absolute;
      final relative = file.path.startsWith('$root/')
          ? file.path.substring(root.length + 1)
          : '';
      if (!RegExp(r'^[A-Za-z0-9_-]+/[a-f0-9]{32}\.(png|jpg|gif|webp|bmp)$')
          .hasMatch(relative)) {
        throw const BackupFailure('恢复日志中的路径无效，已停止清理');
      }
      if (await file.exists()) await file.delete();
    }
  }

  Future<Map<String, dynamic>> export(
    BackupPlan plan, {
    bool skipMissing = false,
  }) => _exclusive((info) async {
    BackupCapture? capture;
    String? existing;
    var stored = false;
    try {
      final savedPlan = await data.store.readRecord('backup/plan/${plan.id}');
      if (savedPlan != null) plan = BackupPlan.fromJson(jsonDecode(savedPlan));
      capture = await data.capture(
        plan,
        check: _check,
        progress: _progress,
        skipMissing: skipMissing,
        cancel: _cancel,
      );
      _check();
      if (plan.allOwners &&
          capture.bundle.count == 0 &&
          !(plan.update &&
              plan.lastFile != null &&
              plan.modules.contains('saved_images'))) {
        throw const BackupFailure('没有可备份的内容');
      }
      var oldBytes = 0;
      if (plan.update && plan.lastFile != null) {
        _progress(0, '正在读取上一份备份');
        final saved = await platform.readExisting(plan, cancel: _cancel);
        existing = saved['path'] as String;
        final expected = plan.files
            .where((f) => f['file'] == plan.lastFile)
            .firstOrNull?['digest'];
        if (expected != null && await _digest(File(existing)) != expected) {
          throw const BackupFailure('原备份文件已变化，已停止覆盖，请核对文件或新建备份');
        }
        oldBytes = saved['bytes'] as int;
      }
      final required = capture.bytes * 3 + oldBytes * 2 + 64 * 1024 * 1024;
      if ((info['freeBytes'] as int) < required) {
        throw BackupFailure('所需临时及输出空间约 ${backupBytes(required)}，当前空间不足；原文件保留');
      }
      final output = '${_task!.path}/output.jnext';
      final result = await runBackupArchive<Map<String, dynamic>>({
        'action': 'write',
        'contentPlan': plan.allOwners,
        'imageOwners': plan.allOwners ? null : plan.owners,
        'unreadableImages': capture.unreadable,
        'bundle': capture.bundle,
        'media': capture.media,
        'existing': existing,
        'output': output,
        'cancel': _cancel,
        'quota': (info['freeBytes'] as int) - 32 * 1024 * 1024,
        'appVersion': info['appVersion'] ?? 'unknown',
      }, onProgress: _progress);
      _check();
      _progress(0, '正在保存并核对目标文件');
      final digest =
          (await sha256
                  .bind(
                    File(output).openRead().map((bytes) {
                      _check();
                      return bytes;
                    }),
                  )
                  .first)
              .toString();
      final published = await platform.publish(plan, output, digest, _cancel!);
      final bundle = result['bundle'] as BackupBundle;
      final files = [
        ...plan.files,
        {
          'file': published['file'],
          'folderName': plan.folderName,
          'folder': plan.folder,
          'digest': digest,
          'bundleId': bundle.id,
          'revision': bundle.revision,
          'count': bundle.count,
          'partial': bundle.partial,
          'name': published['name'],
          'at': DateTime.now().toUtc().toIso8601String(),
          'bytes': published['bytes'],
        },
      ];
      final warnings = <String>[
        if ((published['warning'] as String? ?? '').isNotEmpty)
          published['warning'] as String,
      ];
      // Only the replaced generation disappears. Keep other independently
      // created snapshots in the ledger across mode/destination changes.
      final kept = files
          .where((file) => !plan.update || file['file'] != plan.lastFile)
          .toList();
      final beforeCleanup = plan.change({
        'lastFile': published['file'],
        'lastRun': DateTime.now().toUtc().toIso8601String(),
        'scheduledAt': plan.automatic
            ? plan.next(DateTime.now()).toUtc().toIso8601String()
            : null,
        'status': bundle.partial ? '部分内容未备份' : '已完成',
        'files': kept,
      });
      await data.store.writeRecord(
        'backup/plan/${plan.id}',
        jsonEncode(beforeCleanup.toJson()),
      );
      stored = true;
      try {
        await platform.commitPublication(plan.id, published['file'] as String);
      } catch (_) {
        warnings.add('新备份已保存，上一份有效文件暂未清理，将在下次任务前恢复核对');
      }
      if (!plan.update && plan.keep > 0) {
        while (kept.length > plan.keep) {
          try {
            await platform.removeOwned(plan.id, kept.first['file'] as String);
            kept.removeAt(0);
          } catch (_) {
            warnings.add('新备份已保存，超出保留数量的旧文件未能清理');
            break;
          }
        }
      }
      final updated = plan.change({
        'lastFile': published['file'],
        'lastRun': DateTime.now().toUtc().toIso8601String(),
        'scheduledAt': plan.automatic
            ? plan.next(DateTime.now()).toUtc().toIso8601String()
            : null,
        'status': bundle.partial
            ? '部分内容未备份'
            : warnings.isEmpty
            ? '已完成'
            : warnings.join('；'),
        'files': kept,
      });
      await data.store.writeRecord(
        'backup/plan/${plan.id}',
        jsonEncode(updated.toJson()),
      );
      await load();
      try {
        await platform.schedule(plans);
      } catch (_) {
        warnings.add('本次备份已完成，下一次自动安排未保存，请重新打开方案检查');
      }
      final report = {
        'file': published['file'],
        'folderName': plan.folderName,
        'name': published['name'],
        'bytes': published['bytes'],
        'count': bundle.count,
        'partial': bundle.partial,
        'omissions': bundle.omissions,
        'warnings': warnings,
      };
      _state(
        BackupActivity(
          result: report,
          message: bundle.partial ? '备份完成，但有缺失内容' : '备份已保存并通过校验',
        ),
      );
      return report;
    } catch (error) {
      final currentPlan = stored
          ? BackupPlan.fromJson(
              jsonDecode(
                (await data.store.readRecord('backup/plan/${plan.id}'))!,
              ),
            )
          : plan;
      final next = currentPlan.change({
        if (plan.automatic &&
            !(error is BackupFailure && error.message.contains('任务已取消')))
          'scheduledAt': plan.next(DateTime.now()).toUtc().toIso8601String(),
        'status': error is BackupFailure
            ? error.message
            : stored
            ? '备份文件已保存，后续处理未完成，请核对'
            : '备份未完成，上一份有效文件保留',
      });
      await data.store.writeRecord(
        'backup/plan/${plan.id}',
        jsonEncode(next.toJson()),
      );
      rethrow;
    } finally {
      for (final lease in capture?.leases ?? <String>[]) {
        await platform.closeMedia(lease);
      }
      if (existing != null && await File(existing).exists()) {
        await File(existing).delete();
      }
    }
  });

  Future<BackupBundle?> inspect({
    BackupPlan? plan,
    String? token,
  }) => _exclusive((info) async {
    _progress(0, '请选择 .jnext 备份文件');
    final file = plan == null
        ? await platform.pickBackup(cancel: _cancel)
        : await platform.readExisting(
            plan.change({'lastFile': token}),
            cancel: _cancel,
          );
    if (file == null) return null;
    try {
      _progress(0, '正在校验备份');
      final bundle = await runBackupArchive<BackupBundle>({
        'path': file['path'],
        'cancel': _cancel,
        'quota': (info['freeBytes'] as int) + (file['bytes'] as int),
      }, onProgress: _progress);
      // Retain only this explicitly selected, verified input until restore or
      // cancellation. It is not moved into the user's media library.
      final kept = '${info['path']}/selected-${backupId()}.jnext';
      await File(file['path'] as String).rename(kept);
      _selected = kept;
      selectedName = file['name'] as String?;
      _state(const BackupActivity());
      return BackupBundle(
        id: bundle.id,
        created: bundle.created,
        updated: bundle.updated,
        revision: bundle.revision,
        modules: bundle.modules,
        omissions: bundle.omissions,
        unsupported: bundle.unsupported,
        sourcePath: kept,
      );
    } finally {
      final input = File(file['path'] as String);
      if (await input.exists()) await input.delete();
    }
  });

  Future<void> discard(BackupBundle bundle) async {
    if (bundle.sourcePath case final String path) {
      if (_selected == path) _selected = null;
      final root = (await platform.workspace())['path'] as String;
      if (File(path).parent.path == root &&
          RegExp(r'^selected-[a-f0-9]{32}\.jnext$')
              .hasMatch(path.split('/').last) &&
          await File(path).exists()) {
        await File(path).delete();
      }
    }
  }

  Future<Map<String, dynamic>> restore(
    BackupBundle bundle,
    Set<String> selected, {
    String? videoFolder,
    bool preferBackup = false,
    MediaLinks? mediaLinks,
  }) => _exclusive((info) async {
    if (selected.isEmpty ||
        selected.any((m) => !bundle.modules.containsKey(m))) {
      throw const BackupFailure('请选择可恢复的内容');
    }
    final source = bundle.sourcePath;
    if (source == null || !await File(source).exists()) {
      throw const BackupFailure('备份选择已失效，请重新选择');
    }
    final hasMedia = selected.any((k) => categoryOf(k) == 'local_media');
    final links = hasMedia
        ? mediaLinks ?? await resolveMedia(bundle)
        : MediaLinks();
    if (hasMedia) {
      for (final r in assetsOf(bundle)) {
        if (links.matched[r.id] case final String identity) {
          final parts = jsonDecode(identity) as List;
          if (!await platform.mediaAvailable(
            parts.first as String,
            parts.last as String,
          )) {
            throw const BackupFailure('本地文件不可读，请重新关联');
          }
        }
      }
    }
    final required = await restoreSpace(bundle, selected, links);
    if ((info['freeBytes'] as int) < required) {
      throw BackupFailure('恢复预计需要约 ${backupBytes(required)} 的临时与文件空间，当前空间不足');
    }
    _progress(0, '正在暂存并校验所选内容');
    final extracted = await runBackupArchive<Map<String, String>>({
      'path': source,
      'cancel': _cancel,
      'quota': (info['freeBytes'] as int) + await File(source).length(),
      'extractTo': _task!.path,
      'selected': selected.toList(),
      'paths': <String>[
        for (final key in selected)
          for (final r in bundle.modules[key] ?? <BackupRecord>[])
            if (!isAsset(r) || links.copy(r))
              if (r.data['mediaPath'] case final String path) path,
      ],
    }, onProgress: _progress);
    final pending = hasMedia
        ? _linkedBundle(bundle, links, pending: true)
        : null;
    if (hasMedia) {
      bundle = _linkedBundle(bundle, links);
      selected = {...selected, 'local_media'}..remove('media_library');
    }
    final current = await data.storage.backupSnapshot();
    final restoredImages = <String, String>{},
        restoredVideos = <String, Map<String, dynamic>>{};
    // Validate all selected logical records before creating any library files.
    await data.prepareRestore(
      bundle,
      selected,
      {
        for (final r in bundle.modules['saved_images'] ?? <BackupRecord>[])
          r.identity:
              '${backupIdentity([r.owner, r.id]).substring(0, 32)}.${(r.data['mediaPath'] as String).split('.').last}',
      },
      {
        for (final r in bundle.modules['local_media'] ?? <BackupRecord>[])
          if (isAsset(r) && links.copy(r))
            r.id: {
              'directory': 'validation',
              'file': r.id,
              'parent': 'validation',
              'directoryName': 'validation',
              'bytes': r.data['bytes'],
            },
      },
      links: links.matched,
      snapshot: current,
      preferBackup: preferBackup,
    );
    final created = <String>[], replaced = <String>[];
    var repaired = 0, imageConflicts = 0;
    var restoredFiles = 0, duplicateFiles = 0;
    Map<String, dynamic>? group;
    var committed = false;
    final taskId = _task!.path.split('/').last.substring('task-'.length);
    final journal = File('${_task!.path}/restore-journal.json');
    Future<void> log() => journal.writeAsString(
      jsonEncode({
        'id': taskId,
        'images': created,
        'replaced': replaced,
        'group': group,
      }),
      flush: true,
    );
    await log();
    try {
      if (selected.contains('saved_images')) {
        final root = await data.images.directory();
        final rows = bundle.modules['saved_images'] ?? <BackupRecord>[];
        final imageIndex = _imageIndex(current, rows);
        for (final r in rows) {
          _check();
          final existing = imageIndex[r.identity];
          final path = backupString(r.data, 'mediaPath', max: 300),
              hash = backupString(r.data, 'fileId', max: 64);
          final source = extracted[path];
          if (source == null || !path.startsWith('media/images/')) {
            throw const BackupFailure('图片原文件缺失');
          }
          final input = await File(source).open();
          final String extension;
          try {
            extension = originalImageExtension(await input.read(64));
          } finally {
            await input.close();
          }
          if (!path.endsWith('.$extension')) {
            throw const BackupFailure('图片格式校验失败');
          }
          final name = existing?.file ?? _imageName(r);
          if (!name.endsWith('.$extension')) {
            throw const BackupFailure('已有图片格式不同，未覆盖');
          }
          final target = File('${root.path}/${backupScope(r.owner)}/$name');
          if (await target.exists()) {
            if (await _digest(target) == hash) {
              if (existing != null) duplicateFiles++;
              if (existing == null) restoredImages[r.identity] = name;
              continue;
            }
            if (existing == null) throw const BackupFailure('恢复位置存在不同文件，未覆盖');
            if (!await _brokenImage(target, extension)) {
              imageConflicts++;
              if (!preferBackup) continue;
            }
            replaced.add(target.path);
            await log();
            await target.rename('${target.path}.previous-$taskId');
          } else {
            created.add(target.path);
            await log();
          }
          await target.parent.create(recursive: true);
          await File(source).copy(target.path);
          if (await _digest(target) != hash) {
            throw const BackupFailure('图片写入校验失败');
          }
          if (existing != null) repaired++;
          restoredFiles++;
          if (existing == null) restoredImages[r.identity] = name;
        }
      }
      if (selected.contains('local_media')) {
        for (final r in bundle.modules['local_media'] ?? <BackupRecord>[]) {
          if (!isAsset(r)) continue;
          _check();
          if (links.matched.containsKey(r.id)) {
            duplicateFiles++;
            continue;
          }
          if (videoFolder == null) throw const BackupFailure('请选择视频恢复目录');
          group ??= await platform.beginRestore(videoFolder, taskId);
          await log();
          final path = backupString(r.data, 'mediaPath', max: 300),
              hash = backupString(r.data, 'fileId', max: 64);
          if (extracted[path] == null ||
              !path.startsWith(
                r.kind == 'picture' ? 'media/images/' : 'media/videos/',
              )) {
            throw const BackupFailure('视频原文件缺失');
          }
          final restored = await platform.restoreVideo(
            group,
            extracted[path]!,
            backupString(r.data, 'name', max: 1000),
            hash,
            _cancel!,
          );
          restoredFiles++;
          restoredVideos[r.id] = {
            ...restored,
            'parent': group['name'],
            'directoryName': group['name'],
          };
        }
      }
      _check();
      _progress(1, '正在合并本机记录');
      final prepared = await data.prepareRestore(
        bundle,
        selected,
        restoredImages,
        restoredVideos,
        links: links.matched,
        preferBackup: preferBackup,
      );
      final snapshot = prepared.snapshot;
      final merged = await data.storage.mergeBackup(
        LocalBackupSnapshot(
          preferBackup: preferBackup,
          records: {
            ...snapshot.records,
            'backup/restore-commit/$taskId': 'complete',
          },
          drafts: snapshot.drafts,
          favorites: snapshot.favorites,
          history: snapshot.history,
          replacements: {
            ...snapshot.replacements,
            if (pending != null)
              'backup/unlinked/${backupIdentity(bundle.id)}': (
                before: current
                    .records['backup/unlinked/${backupIdentity(bundle.id)}'],
                after: jsonEncode([
                  for (final r in pending.modules['local_media']!) r.toJson(),
                ]),
              ),
          },
        ),
      );
      committed = true;
      var preferenceConflicts = 0,
          preferenceFailures = 0,
          restoredPreferences = 0;
      for (final e in prepared.preferences.entries) {
        if (data.preferences.containsKey(e.key)) {
          if (jsonEncode(data.preferences.get(e.key)) == jsonEncode(e.value)) {
            duplicateFiles++;
            continue;
          }
          preferenceConflicts++;
          if (!preferBackup) continue;
        }
        try {
          final success = switch (e.value) {
            final String v => await data.preferences.setString(e.key, v),
            final bool v => await data.preferences.setBool(e.key, v),
            final int v => await data.preferences.setInt(e.key, v),
            final double v => await data.preferences.setDouble(e.key, v),
            final List v => await data.preferences.setStringList(
              e.key,
              v.cast<String>(),
            ),
            _ => false,
          };
          if (!success) {
            preferenceFailures++;
          } else {
            restoredPreferences++;
          }
        } catch (_) {
          preferenceFailures++;
        }
      }
      if (group != null) await platform.finishRestore(group);
      await _resolveReplacements(replaced, taskId, true);
      await journal.delete();
      await data.store.writeRecord('backup/restore-commit/$taskId', null);
      final report = {
        'added': merged.added - 1,
        'restoredFiles': restoredFiles,
        'repaired': repaired,
        'preferBackup': preferBackup,
        'unlinked': pending == null ? 0 : assetsOf(pending).length,
        'duplicates': merged.duplicates + prepared.duplicates + duplicateFiles,
        'conflicts':
            merged.conflicts +
            prepared.conflicts +
            preferenceConflicts +
            imageConflicts,
        'preferenceFailures': preferenceFailures,
        'restoredPreferences': restoredPreferences,
        'warnings': [if (restoredPreferences > 0) '部分浏览偏好将在重新进入页面或重启应用后生效'],
        'partial': bundle.partial || preferenceFailures > 0,
        'unsupported': bundle.unsupported,
      };
      _state(
        BackupActivity(
          result: report,
          message: preferenceFailures > 0 ? '记录已恢复，部分偏好未保存' : '已合并所选内容',
        ),
      );
      return report;
    } catch (_) {
      if (!committed) {
        await _rollbackImages(created);
        await _resolveReplacements(replaced, taskId, false);
        if (group != null) await platform.rollbackRestore(group);
        if (await journal.exists()) await journal.delete();
      }
      rethrow;
    }
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
