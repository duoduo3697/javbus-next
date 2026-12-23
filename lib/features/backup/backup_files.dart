part of 'backup_repository.dart';

class BackupFile {
  const BackupFile(this.plan, this.row, this.state, this.folder, this.bytes);
  final BackupPlan plan;
  final Map<String, dynamic> row;
  final String state, folder;
  final int bytes;
  String get token => row['file'] as String;
  String get name => row['name'] as String;
  bool get available => state == 'ready';
  String get status => switch (state) {
    'ready' => '可用',
    'missing' => '原位置未找到文件',
    'changed' => '文件已变化',
    'denied' => '目录授权失效',
    _ => '暂时无法读取',
  };
  String get date =>
      DateTime.parse(row['at'] as String).toLocal().toString().substring(0, 16);
}

extension BackupFiles on BackupRepository {
  Future<List<BackupFile>> files() async {
    final result = <BackupFile>[];
    for (final plan in [...plans, ...retired]) {
      for (final row in plan.files) {
        final status = await platform.status(plan.id, row);
        result.add(
          BackupFile(
            plan,
            row,
            status['state'] as String,
            status['folder'] as String? ??
                row['folderName'] as String? ??
                plan.folderName,
            status['bytes'] as int? ?? row['bytes'] as int,
          ),
        );
      }
    }
    return result..sort((a, b) => b.date.compareTo(a.date));
  }

  Future<void> _changeFile(
    BackupFile f, {
    Map<String, dynamic>? folder,
    bool forget = false,
  }) => _configure(() async {
    final active = plans.any((p) => p.id == f.plan.id);
    final plan = (active ? plans : retired).firstWhere(
      (p) => p.id == f.plan.id,
    );
    final item = plan.files.firstWhere((e) => e['file'] == f.token);
    final last = plan.lastFile == f.token;
    if (forget) {
      final status = await platform.status(plan.id, item);
      if (status['state'] == 'ready') {
        throw const BackupFailure('文件已恢复访问，请刷新列表后查看');
      }
    } else if (folder == null) {
      await platform.call('deleteVerified', {'plan': plan.id, ...item});
    } else {
      await platform.call('relocate', {
        'plan': plan.id,
        ...item,
        'folder': folder['token'],
      });
    }
    final next = plan.change({
      'files': [
        for (final e in plan.files)
          if (e != item)
            e
          else if (folder != null)
            {...e, 'folderName': folder['name'], 'folder': folder['token']},
      ],
      if (last && folder == null) ...{
        'lastFile': null,
        'status': null,
        'lastRun': null,
      },
      if (last && folder != null && plan.update) ...{
        'folderName': folder['name'],
        'folder': folder['token'],
      },
    });
    await data.store.writeRecord(
      'backup/${active ? 'plan' : 'detached'}/${plan.id}',
      !active && next.files.isEmpty ? null : jsonEncode(next.toJson()),
    );
    await load();
  });
  Future<void> forgetFile(BackupFile file) => _changeFile(file, forget: true);
  Future<void> deleteFile(BackupFile file) => _changeFile(file);
  Future<void> relocate(BackupFile file, Map<String, dynamic> folder) =>
      _changeFile(file, folder: folder);

  Future<int> temporaryBytes({bool clean = false}) => _configure(() async {
    final root = Directory((await platform.workspace())['path'] as String);
    var bytes = 0;
    for (final entry in root.listSync(followLinks: false)) {
      final name = entry.path.split('/').last;
      if (entry is Directory &&
          RegExp(r'^task-[a-f0-9]{32}$').hasMatch(name) &&
          !await File('${entry.path}/restore-journal.json').exists()) {
        await for (final f in entry.list(recursive: true, followLinks: false)) {
          if (f is File) bytes += await f.length();
        }
        if (clean) await entry.delete(recursive: true);
      } else if (entry is File &&
          entry.path != _selected &&
          RegExp(
            r'^(input-[a-zA-Z0-9-]+\.jnext|source-[a-f0-9-]+|selected-[a-f0-9]{32}\.jnext)$',
          ).hasMatch(name)) {
        bytes += await entry.length();
        if (clean) await entry.delete();
      }
    }
    return bytes;
  });
  Future<Map<String, BackupBundle>> pendingMedia() async {
    final rows = await data.store.records('backup/unlinked/');
    return {
      for (final e in rows.entries)
        if (e.value != '[]')
          e.key: BackupBundle(
            id: e.key,
            created: '',
            updated: '',
            modules: {
              'local_media': (jsonDecode(e.value) as List)
                  .map(BackupRecord.fromJson)
                  .toList(),
            },
          ),
    };
  }

  Future<void> linkPending(BackupBundle bundle, MediaLinks links) => _configure(
    () async {
      if (links.matched.isEmpty) return;
      final current = await data.store.readRecord(bundle.id);
      if (!bundle.id.startsWith('backup/unlinked/') ||
          current !=
              jsonEncode(
                bundle.modules['local_media']!.map((r) => r.toJson()).toList(),
              )) {
        throw const BackupFailure('待关联记录已变化，请刷新');
      }
      final prepared = await data.prepareRestore(
        _linkedBundle(bundle, links),
        {'local_media'},
        {},
        {},
        links: links.matched,
        appendMembers: true,
      );
      final remaining = _linkedBundle(bundle, links, pending: true);
      await data.storage.mergeBackup(
        LocalBackupSnapshot(
          records: prepared.snapshot.records,
          replacements: {
            ...prepared.snapshot.replacements,
            bundle.id: (
              before: current,
              after: jsonEncode([
                for (final r in remaining.modules['local_media']!) r.toJson(),
              ]),
            ),
          },
        ),
      );
    },
  );
}
