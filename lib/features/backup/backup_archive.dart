import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';

import 'backup_models.dart';

const backupMetadataLimit = 16 * 1024 * 1024;
const backupEntryLimit = 100000;

void checkBackupCancelled(String? path) {
  if (path != null && File(path).existsSync()) {
    throw const BackupFailure('任务已取消，原文件与上一份有效备份保留');
  }
}

class _DigestResult implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

class _CheckedInput extends InputFileStream {
  _CheckedInput(String path, this.cancel)
    : super.withFileBuffer(FileBuffer(FileHandle(path)));
  final String? cancel;
  @override
  int readInto(Uint8List into, int at, int count) {
    checkBackupCancelled(cancel);
    return super.readInto(into, at, count);
  }

  @override
  InputStream readBytes(int count) {
    checkBackupCancelled(cancel);
    return super.readBytes(count);
  }
}

/// Every decompressed byte passes the quota before being written, including
/// streams whose declared ZIP size is false. No media is inflated into RAM.
class _BoundedOutput extends OutputStream {
  _BoundedOutput(this.target, this.limit, this.cancel, this.progress)
    : super(byteOrder: ByteOrder.littleEndian) {
    hash = sha256.startChunkedConversion(digest);
  }
  final OutputStream? target;
  final int limit;
  final String? cancel;
  final void Function(int)? progress;
  final digest = _DigestResult();
  late final ByteConversionSink hash;
  int count = 0;
  @override
  int get length => count;
  @override
  void writeBytes(List<int> bytes, {int? length}) {
    checkBackupCancelled(cancel);
    final n = length ?? bytes.length;
    if (n < 0 || count + n > limit) {
      throw const BackupFailure('备份条目超过声明大小或允许的空间');
    }
    final data = n == bytes.length ? bytes : bytes.sublist(0, n);
    hash.add(data);
    target?.writeBytes(data);
    count += n;
    progress?.call(count);
  }

  @override
  void writeByte(int value) => writeBytes([value]);
  @override
  void writeStream(InputStream stream) {
    final held = stream.position;
    final buffer = Uint8List(1024 * 1024);
    try {
      while (!stream.isEOS) {
        final n = stream.readInto(buffer, 0, buffer.length);
        if (n <= 0) break;
        writeBytes(Uint8List.sublistView(buffer, 0, n));
      }
    } finally {
      stream.setPosition(held);
    }
  }

  @override
  void flush() => target?.flush();
  @override
  void clear() => throw UnsupportedError('Backup streams are append-only');
  @override
  Uint8List subset(int start, [int? end]) =>
      target?.subset(start, end) ??
      (throw UnsupportedError('No random access'));
  @override
  void closeSync() {
    hash.close();
    target?.closeSync();
  }
}

class _OpenedBackup {
  _OpenedBackup(this.path, this.cancel, this.quota, this.progress);
  final String path;
  final String? cancel;
  final int quota;
  final void Function(double, String)? progress;
  late final InputFileStream input;
  late final Archive archive;
  late final BackupBundle bundle;
  late final Map<String, Map<String, dynamic>> index;
  final extracted = <String, String>{};

  void open({String? extractTo, Set<String>? selected, Set<String>? paths}) {
    checkBackupCancelled(cancel);
    input = InputFileStream(path);
    try {
      final directory = ZipDirectory();
      for (final header in directory.headers(input, verify: true)) {
        if (directory.fileHeaders.length >= backupEntryLimit) {
          throw const BackupFailure('备份条目过多');
        }
        directory.fileHeaders.add(header);
      }
      if (directory.fileHeaders.length > backupEntryLimit) {
        throw const BackupFailure('备份条目过多');
      }
      final names = <String>{};
      var declared = 0, metadataBytes = 0;
      for (final h in directory.fileHeaders) {
        final name = h.filename;
        final mode = h.externalFileAttributes >> 16 & 0xf000;
        if (!safeBackupPath(name) ||
            !names.add(name) ||
            (mode != 0 && mode != 0x8000) ||
            h.generalPurposeBitFlag & 1 != 0) {
          throw const BackupFailure('备份包含重复、加密或不安全的条目');
        }
        if (h.uncompressedSize < 0 ||
            (name.endsWith('.json') &&
                h.uncompressedSize > backupMetadataLimit)) {
          throw const BackupFailure('备份元数据过大');
        }
        if (name.startsWith('media/') && h.compressionMethod != 0) {
          throw const BackupFailure('备份媒体必须使用未压缩的原文件');
        }
        declared += h.uncompressedSize;
        if (name.endsWith('.json')) metadataBytes += h.uncompressedSize;
        if (metadataBytes > 64 * 1024 * 1024) {
          throw const BackupFailure('备份元数据总量过大');
        }
        if (declared > quota) throw const BackupFailure('备份超过可处理的总大小');
      }
      archive = ZipDecoder().decodeStream(input, verify: true);
      if (!names.containsAll({'manifest.json', 'owners.json', 'files.json'})) {
        throw const BackupFailure('不是有效的 JNext 备份');
      }
      final manifest = _json('manifest.json');
      if (manifest['format'] != backupFormat ||
          manifest['formatVersion'] != 1) {
        throw const BackupFailure('备份格式较新或无法识别，请更新 JNext');
      }
      if ((manifest['requiredFeatures'] as List? ?? []).isNotEmpty) {
        throw const BackupFailure('备份需要当前版本不支持的能力，请更新 JNext');
      }
      if (manifest['ownersFile'] != 'owners.json' ||
          manifest['filesIndex'] != 'files.json') {
        throw const BackupFailure('公共备份文件位置无效');
      }
      final rawIndex = _json('files.json');
      if (rawIndex['schemaVersion'] != 1 || rawIndex['files'] is! List) {
        throw const BackupFailure('文件索引版本不受支持');
      }
      index = {};
      for (final v in rawIndex['files'] as List) {
        final j = backupMap(v);
        final name = backupString(j, 'path', max: 300);
        if (name == 'manifest.json' ||
            name == 'files.json' ||
            !safeBackupPath(name) ||
            index.containsKey(name)) {
          throw const BackupFailure('文件索引重复或无效');
        }
        final size = backupInt(j, 'sizeBytes');
        final hash = backupString(j, 'sha256', max: 64);
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
            archive.find(name)?.size != size) {
          throw const BackupFailure('文件索引与条目不符');
        }
        index[name] = j;
      }
      if (index.length != names.length - 2 || !names.containsAll(index.keys)) {
        throw const BackupFailure('备份有未登记或缺失的文件');
      }
      final ownerData = _json('owners.json');
      if (ownerData['schemaVersion'] != 1 || ownerData['owners'] is! List) {
        throw const BackupFailure('账号索引版本不受支持');
      }
      final owners = <String>{};
      for (final value in ownerData['owners'] as List) {
        final id = backupString(backupMap(value), 'id', max: 300);
        if (!validBackupOwner(id) || !owners.add(id)) {
          throw const BackupFailure('账号索引无效');
        }
      }
      final modules = <String, List<BackupRecord>>{}, unsupported = <String>[];
      final modulePaths = <String>{};
      if (manifest['modules'] is! List) throw const BackupFailure('备份模块列表无效');
      for (final value in manifest['modules'] as List) {
        final j = backupMap(value),
            id = backupString(backupMap(value), 'id', max: 80);
        final modulePath = backupString(j, 'path', max: 300);
        if (!modulePath.startsWith('data/') ||
            !modulePaths.add(modulePath) ||
            !index.containsKey(modulePath)) {
          throw const BackupFailure('备份模块路径无效');
        }
        final requires = j['requires'] as List? ?? [];
        if (requires.isNotEmpty) {
          unsupported.add(id);
          continue;
        }
        if (!backupModules.containsKey(id) || j['schemaVersion'] != 1) {
          unsupported.add(id);
          continue;
        }
        if (modules.containsKey(id)) throw const BackupFailure('备份模块重复');
        if ((id == 'saved_images' || id == 'local_media') &&
            j['mediaMode'] != 'embedded') {
          throw const BackupFailure('此媒体备份不含原文件，当前版本无法完整恢复');
        }
        final data = _json(modulePath);
        if (data['schemaVersion'] != 1 || data['records'] is! List) {
          throw const BackupFailure('备份模块内容无效');
        }
        final records = (data['records'] as List)
            .map(BackupRecord.fromJson)
            .toList();
        if (records.length !=
            backupInt(j, 'recordCount', max: backupEntryLimit)) {
          throw const BackupFailure('备份记录数量不符');
        }
        final ids = <String>{};
        for (final r in records) {
          if (!owners.contains(r.owner) || !ids.add(r.identity)) {
            throw const BackupFailure('记录重复或账号归属缺失');
          }
          if (r.data['fileId'] case final String hash) {
            final mediaPath = backupString(r.data, 'mediaPath', max: 300);
            if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
                !mediaPath.startsWith('media/') ||
                index[mediaPath]?['sha256'] != hash) {
              throw const BackupFailure('媒体引用缺失或不匹配');
            }
            final actual = index[mediaPath]!['sizeBytes'];
            if (r.data['bytes'] != null && r.data['bytes'] != actual) {
              throw const BackupFailure('媒体大小不匹配');
            }
            r.data['bytes'] = actual;
          }
        }
        modules[id] = records;
      }
      if (index.keys
          .where((p) => p.startsWith('data/'))
          .any((p) => !modulePaths.contains(p))) {
        throw const BackupFailure('存在未声明的数据模块');
      }
      final omissions = (manifest['omissions'] as List? ?? [])
          .map((v) => v.toString())
          .toList();
      if (!{'complete', 'partial'}.contains(manifest['completion']) ||
          (manifest['completion'] == 'partial' && omissions.isEmpty) ||
          (manifest['completion'] == 'complete' && omissions.isNotEmpty)) {
        throw const BackupFailure('备份完整性标记无效');
      }
      bundle = BackupBundle(
        id: backupString(manifest, 'backupId', max: 80),
        created: _date(manifest, 'createdAt'),
        updated: _date(manifest, 'updatedAt'),
        revision: switch (backupInt(manifest, 'revision')) {
          0 => throw const BackupFailure('备份修订号无效'),
          final revision => revision,
        },
        modules: modules,
        omissions: omissions,
        unsupported: unsupported,
        sourcePath: path,
      );
      final needed = modules.entries
          .where((e) => selected == null || selected.contains(e.key))
          .expand((e) => e.value)
          .map((r) => r.data['mediaPath'])
          .whereType<String>()
          .toSet();
      var verified = 0, lastReport = -1;
      for (final e in index.entries) {
        checkBackupCancelled(cancel);
        final file = archive.find(e.key)!;
        OutputFileStream? target;
        if (extractTo != null &&
            needed.contains(e.key) &&
            (paths == null || paths.contains(e.key))) {
          final output = File('$extractTo/${e.key}');
          output.parent.createSync(recursive: true);
          target = OutputFileStream(output.path);
          extracted[e.key] = output.path;
        }
        final base = verified;
        final output = _BoundedOutput(
          target,
          e.value['sizeBytes'] as int,
          cancel,
          (n) {
            final percent = declared == 0
                ? 100
                : ((base + n) * 100 ~/ declared);
            if (percent != lastReport) {
              lastReport = percent;
              progress?.call(percent / 100, '正在校验备份');
            }
          },
        );
        try {
          file.writeContent(output, freeMemory: false);
        } finally {
          output.closeSync();
        }
        if (output.count != e.value['sizeBytes'] ||
            output.digest.value.toString() != e.value['sha256']) {
          throw const BackupFailure('备份文件已损坏，未写入本机数据');
        }
        verified += output.count;
      }
    } catch (_) {
      input.closeSync();
      rethrow;
    }
  }

  String _date(Map<String, dynamic> j, String key) {
    final text = backupString(j, key, max: 40);
    if (!text.endsWith('Z') || DateTime.tryParse(text) == null) {
      throw const BackupFailure('备份时间格式无效');
    }
    return text;
  }

  Map<String, dynamic> _json(String path) {
    final entry = archive.find(path);
    if (entry == null || entry.size > backupMetadataLimit) {
      throw const BackupFailure('备份元数据缺失或过大');
    }
    final memory = OutputMemoryStream();
    final checked = _BoundedOutput(memory, backupMetadataLimit, cancel, null);
    entry.writeContent(checked, freeMemory: false);
    checked.hash.close();
    return backupMap(jsonDecode(utf8.decode(memory.getBytes())));
  }

  void close() => input.closeSync();
}

bool safeBackupPath(String name) => RegExp(
  r'^(manifest\.json|owners\.json|files\.json|data/[a-z][a-z0-9-]*\.json|media/(images|videos)/[a-f0-9]{64}\.[a-z0-9]{1,5})$',
).hasMatch(name);

/// The worker owns every archive stream. Only models and paths cross isolates.
Future<T> runBackupArchive<T>(
  Map<String, dynamic> request, {
  void Function(double, String)? onProgress,
}) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(
    _backupArchiveWorker,
    [port.sendPort, request],
    onExit: port.sendPort,
    onError: port.sendPort,
    errorsAreFatal: true,
  );
  try {
    await for (final value in port) {
      if (value == null) throw const BackupFailure('备份任务中断，未报告成功');
      final message = value as List;
      if (message[0] == 'progress') {
        onProgress?.call(message[1] as double, message[2] as String);
      }
      if (message[0] == 'done') return message[1] as T;
      if (message[0] == 'error') throw BackupFailure(message[1] as String);
    }
    throw const BackupFailure('备份任务意外结束');
  } finally {
    port.close();
    isolate.kill(priority: Isolate.immediate);
  }
}

void _backupArchiveWorker(List<dynamic> arguments) {
  final port = arguments[0] as SendPort,
      task = arguments[1] as Map<String, dynamic>;
  void progress(double n, String text) => port.send(['progress', n, text]);
  try {
    if (task['action'] == 'write') {
      port.send(['done', _writeBackup(task, progress)]);
    } else {
      final reader = _OpenedBackup(
        task['path'] as String,
        task['cancel'] as String?,
        task['quota'] as int,
        progress,
      );
      reader.open(
        extractTo: task['extractTo'] as String?,
        paths: (task['paths'] as List<String>?)?.toSet(),
        selected: (task['selected'] as List<String>?)?.toSet(),
      );
      try {
        port.send([
          'done',
          task['extractTo'] == null ? reader.bundle : reader.extracted,
        ]);
      } finally {
        reader.close();
      }
    }
  } catch (error) {
    port.send([
      'error',
      error is BackupFailure ? error.message : '备份读写或校验失败，请检查文件与可用空间',
    ]);
  }
}

Map<String, dynamic> _writeBackup(
  Map<String, dynamic> task,
  void Function(double, String) progress,
) {
  final incoming = task['bundle'] as BackupBundle;
  final cancel = task['cancel'] as String?, path = task['output'] as String;
  final quota = task['quota'] as int;
  _OpenedBackup? old;
  final modules = <String, List<BackupRecord>>{};
  if (task['existing'] case final String existing) {
    old = _OpenedBackup(existing, cancel, quota, progress)..open();
    if (old.bundle.unsupported.isNotEmpty) {
      old.close();
      throw const BackupFailure('已有备份含不支持的模块，已停止更新并保留原文件');
    }
    modules.addAll(old.bundle.modules);
    // Mirror only selected image scopes. A read failure is never a deletion.
    if (incoming.modules.containsKey('saved_images')) {
      final scopes = task['imageOwners'] as List?;
      final keep = (task['unreadableImages'] as List? ?? []).toSet();
      modules['saved_images'] = [
        for (final r in modules['saved_images'] ?? <BackupRecord>[])
          if ((scopes != null && !scopes.contains(r.owner)) ||
              keep.contains(r.identity))
            r,
      ];
    }
    if (task['contentPlan'] == true) {
      modules.remove('pending_submissions');
      modules.remove('online_favorites');
      if (incoming.modules.containsKey('media_library')) {
        final previous = modules.remove('local_media');
        if (!incoming.partial) {
          modules.remove('media_library');
        } else if (previous != null) {
          modules['media_library'] = [
            ...previous,
            ...?modules['media_library'],
          ];
        }
      }
      if (incoming.modules.containsKey('searches')) {
        modules['settings']?.removeWhere((r) => searchPreference(r.id));
      }
    }
  }
  try {
    for (final entry in incoming.modules.entries) {
      final merged = {
        for (final r in modules[entry.key] ?? <BackupRecord>[]) r.identity: r,
      };
      for (final r in entry.value) {
        merged[r.identity] = r;
      }
      modules[entry.key] = merged.values.toList();
    }
    final bundle = BackupBundle(
      id: old?.bundle.id ?? incoming.id,
      created: old?.bundle.created ?? incoming.created,
      updated: incoming.updated,
      revision: (old?.bundle.revision ?? 0) + 1,
      modules: modules,
      omissions: [
        for (final item in old?.bundle.omissions ?? <String>[])
          if (!(incoming.modules.containsKey('saved_images') &&
              task['imageOwners'] == null &&
              item.startsWith('图片收藏：')))
            item,
        ...incoming.omissions,
      ],
    );
    final filePaths = (task['media'] as Map).cast<String, String>();
    final metadata = <String, Uint8List>{};
    Uint8List jsonBytes(Object value) =>
        Uint8List.fromList(utf8.encode(jsonEncode(value)));
    metadata['owners.json'] = jsonBytes({
      'schemaVersion': 1,
      'owners': bundle.owners.map((id) => {'id': id}).toList(),
    });
    for (final entry in modules.entries) {
      metadata['data/${entry.key.replaceAll('_', '-')}.json'] = jsonBytes({
        'schemaVersion': 1,
        'records': entry.value.map((r) => r.toJson()).toList(),
      });
    }
    if (metadata.values.any((b) => b.length > backupMetadataLimit)) {
      throw const BackupFailure('所选记录过多，请缩小备份范围');
    }
    final referenced = modules.values
        .expand((r) => r)
        .map((r) => r.data['mediaPath'])
        .whereType<String>()
        .toSet();
    final indices = <String, Map<String, dynamic>>{
      for (final e in metadata.entries)
        e.key: {
          'path': e.key,
          'sizeBytes': e.value.length,
          'sha256': sha256.convert(e.value).toString(),
        },
    };
    var total = metadata.values.fold(0, (n, b) => n + b.length);
    for (final mediaPath in referenced) {
      if (!safeBackupPath(mediaPath)) throw const BackupFailure('媒体路径无效');
      if (filePaths.containsKey(mediaPath)) {
        final f = File(filePaths[mediaPath]!);
        final digest = _DigestResult();
        // Hash streaming reads before ZIP writing; detect a changing source again below.
        final actual = sha256.startChunkedConversion(digest);
        final input = f.openSync();
        var size = 0;
        try {
          final buffer = Uint8List(1024 * 1024);
          while (true) {
            checkBackupCancelled(cancel);
            final n = input.readIntoSync(buffer);
            if (n == 0) break;
            actual.add(Uint8List.sublistView(buffer, 0, n));
            size += n;
          }
        } finally {
          input.closeSync();
          actual.close();
        }
        final hash = digest.value.toString();
        if (!mediaPath.split('/').last.startsWith('$hash.')) {
          throw const BackupFailure('源文件在备份期间发生变化，请重试');
        }
        indices[mediaPath] = {
          'path': mediaPath,
          'sizeBytes': size,
          'sha256': hash,
        };
      } else if (old?.index[mediaPath] != null) {
        indices[mediaPath] = old!.index[mediaPath]!;
      } else {
        throw const BackupFailure('缺少所选媒体原文件');
      }
      total += indices[mediaPath]!['sizeBytes'] as int;
    }
    if (total > quota) throw const BackupFailure('本机临时空间不足，未更新原备份');
    metadata['files.json'] = jsonBytes({
      'schemaVersion': 1,
      'files': indices.values.toList(),
    });
    metadata['manifest.json'] = jsonBytes({
      'format': backupFormat,
      'formatVersion': 1,
      'backupId': bundle.id,
      'createdAt': bundle.created,
      'updatedAt': bundle.updated,
      'revision': bundle.revision,
      'appVersion': task['appVersion'],
      'completion': bundle.partial ? 'partial' : 'complete',
      'ownersFile': 'owners.json',
      'filesIndex': 'files.json',
      'requiredFeatures': [],
      'modules': modules.entries
          .map(
            (e) => {
              'id': e.key,
              'schemaVersion': 1,
              'path': 'data/${e.key.replaceAll('_', '-')}.json',
              'recordCount': e.value.length,
              'mediaMode':
                  const {'saved_images', 'local_media'}.contains(e.key) ||
                      e.value.any((r) => r.data['mediaPath'] != null)
                  ? 'embedded'
                  : 'none',
              'requires': [],
            },
          )
          .toList(),
      'omissions': bundle.omissions,
      'extensions': {},
    });
    final fileOutput = OutputFileStream(path);
    final output = _BoundedOutput(
      fileOutput,
      quota + backupMetadataLimit * 3,
      cancel,
      (n) => progress((n / (total + 1)).clamp(0, 1), '正在写入备份'),
    );
    final encoder = ZipEncoder(streamed: true)..startEncode(output);
    try {
      for (final e in metadata.entries) {
        encoder.add(ArchiveFile.bytes(e.key, e.value));
      }
      for (final mediaPath in referenced) {
        checkBackupCancelled(cancel);
        if (filePaths[mediaPath] case final String source) {
          final stream = _CheckedInput(source, cancel);
          try {
            encoder.add(
              ArchiveFile.stream(mediaPath, stream)
                ..compression = CompressionType.none,
            );
          } finally {
            stream.closeSync();
          }
        } else {
          final entry = old!.archive.find(mediaPath)!;
          encoder.add(
            ArchiveFile.file(mediaPath, entry.size, entry.rawContent!)
              ..compression = CompressionType.none,
            autoClose: false,
          );
        }
      }
      encoder.endEncode();
    } finally {
      output.closeSync();
    }
    final verify = _OpenedBackup(
      path,
      cancel,
      quota + backupMetadataLimit * 3,
      progress,
    )..open();
    verify.close();
    return {'path': path, 'bytes': File(path).lengthSync(), 'bundle': bundle};
  } finally {
    old?.close();
  }
}
