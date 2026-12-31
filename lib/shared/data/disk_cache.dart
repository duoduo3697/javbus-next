import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'shared_reads.dart';

/// One application-wide budget. Cache files contain no session credentials.
final diskCacheProvider = Provider<DiskCache?>((ref) => null);
const cacheGigabyte = 1024 * 1024 * 1024;

/// In-flight reads hold the version at which they started. Links point only
/// forward, so invalidations are collectible once those reads finish.
/// A full clear starts a disconnected chain.
final class CacheGeneration {
  CacheGeneration._();
  ({String key, bool prefix, CacheGeneration next})? _change;

  bool _allows(String key, CacheGeneration current) {
    var version = this;
    while (version != current) {
      final change = version._change;
      if (change == null ||
          (change.prefix ? key.startsWith(change.key) : key == change.key)) {
        return false;
      }
      version = change.next;
    }
    return true;
  }
}

typedef _Write = ({String key, List<int> bytes, CacheGeneration? generation});

// Let a bounded number of unrelated reads run between batches of file stats.
// All mutations still run on the serial queue, including corrupt-file removal.
class _ColdReads {
  _ColdReads(this.writes);
  final List<_Write> writes;
  final _pending = <Future<void> Function()>[];
  int _accepted = 0;

  bool accepts(String key) =>
      _accepted < 16 && !writes.any((write) => write.key == key);

  Future<T> add<T>(Future<T> Function() action) {
    final result = Completer<T>();
    _accepted++;
    _pending.add(() async {
      try {
        result.complete(await action());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<void> drain() async {
    while (_pending.isNotEmpty) {
      await _pending.removeAt(0)();
    }
  }
}

// Explicit size checks must see files purged outside the app too. On large
// caches a single worker avoids one round trip per file on the UI isolate.
Future<int> _physicalSize(String path) => Isolate.run(() {
  var total = 0;
  for (final file in Directory(path).listSync(followLinks: false)) {
    if (file is File) {
      final stat = file.statSync();
      if (stat.type == FileSystemEntityType.file) total += stat.size;
    }
  }
  return total;
});

class DiskCache {
  DiskCache(this.directory, {this.maxBytes = cacheGigabyte});
  final Future<Directory> Function() directory;
  int maxBytes;
  final _entries = <String, String>{};
  final _sizes = <String, int>{};
  final _used = <String, DateTime>{};
  int _indexBytes = 0, _fileBytes = 0;
  bool _measured = false;
  _ColdReads? _coldReads;
  List<_Write>? _batch;
  Future<void>? _batchDone;
  final _requests = SharedReads<String, Uint8List>();
  final _pins = <String, int>{};
  final _reload = <String>{};
  Future<void> _pending = Future.value();
  Directory? _root;
  var _generation = CacheGeneration._();
  CacheGeneration get generation => _generation;
  // Session-local hints can follow a full clear without retaining the chain
  // of individual key invalidations used to fence in-flight writes.
  int _clearRevision = 0;
  int get clearRevision => _clearRevision;
  Future<void> reloadImage(String key) async {
    await remove(key);
    _reload.add(key);
  }

  bool consumeReload(String key) => _reload.remove(key);

  Future<void> pin(String key) => _scheduleRead(key, () async {
    _pins[key] = (_pins[key] ?? 0) + 1;
    final name = _entries[key];
    if (name != null) {
      try {
        await File('${(await _openIndex()).path}/$name')
            .setLastModified(DateTime.now());
        _used[key] = DateTime.now();
      } on Object {
        /* A purged file will be fetched again. */
      }
    }
  });

  Future<void> unpin(String key) => _serial(() async {
    final count = (_pins[key] ?? 1) - 1;
    if (count > 0) {
      _pins[key] = count;
    } else {
      _pins.remove(key);
    }
    try {
      if (_measured && _root != null) await _trim(_root!);
    } on Object {
      /* Retry trimming on the next write. */
    }
  });

  Future<T> _scheduleRead<T>(String key, Future<T> Function() action) {
    final cold = _coldReads;
    if (cold == null || !cold.accepts(key)) return _serial(action);
    // No later write may join the batch ahead of this read.
    _batch = null;
    _batchDone = null;
    return cold.add(action);
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    // Same-key reads, invalidations, pin releases and budget changes are barriers.
    _coldReads = null;
    _batch = null;
    _batchDone = null;
    final result = _pending.then((_) => action());
    _pending = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Directory> _openMeasured() async {
    final root = await _openIndex();
    if (!_measured) await _measure(root);
    return root;
  }

  Future<Directory> _openIndex() async {
    if (_root != null) return _root!;
    final root = await directory();
    await root.create(recursive: true);
    try {
      final data = await File('${root.path}/index.json').readAsBytes();
      _indexBytes = data.length;
      final json = jsonDecode(utf8.decode(data)) as Map;
      final valid = RegExp(r'^[0-9a-f]+\.bin$');
      for (final entry in json.entries) {
        if (entry.key is String &&
            entry.value is String &&
            valid.hasMatch(entry.value as String)) {
          _entries[entry.key as String] = entry.value as String;
        }
      }
    } on Object {
      // An absent or damaged index is regenerable, never a business-data error.
    }
    _root = root;
    return root;
  }

  // Reads and explicit removals need only the index. Reconcile the budget
  // before writing data, resizing or reporting usage.
  Future<void> _measure(Directory root, [_ColdReads? reads]) async {
    final owned = _entries.values.toSet();
    var listed = 0;
    await for (final file in root.list(followLinks: false)) {
      if (file is! File) continue;
      final name = file.path.substring(
        file.path.lastIndexOf(Platform.pathSeparator) + 1,
      );
      if (name != 'index.json' && !owned.contains(name)) await file.delete();
      if (++listed % 128 == 0) await reads?.drain();
    }
    _sizes.clear();
    _fileBytes = 0;
    var dirty = false;
    final entries = _entries.entries.toList();
    const batchSize = 16;
    for (var i = 0; i < entries.length; i += batchSize) {
      if (i % 128 == 0) await reads?.drain();
      final batch = entries.getRange(i, min(i + batchSize, entries.length));
      await Future.wait(
        batch.map((entry) async {
          if (!_entries.containsKey(entry.key)) return;
          final stat = await File('${root.path}/${entry.value}').stat();
          if (stat.type == FileSystemEntityType.file) {
            _sizes[entry.key] = stat.size;
            _fileBytes += stat.size;
            _used[entry.key] = stat.modified;
          } else {
            _entries.remove(entry.key);
            _used.remove(entry.key);
            dirty = true;
          }
        }),
      );
    }
    if (dirty) await _index(root);
    _measured = true;
    await _trim(root);
  }

  Future<void> _index(Directory root) async {
    final part = File('${root.path}/index.part');
    final data = JsonUtf8Encoder().convert(_entries);
    await part.writeAsBytes(data, flush: true);
    await part.rename('${root.path}/index.json');
    _indexBytes = data.length;
  }

  Future<Uint8List?> read(String key) => _scheduleRead(key, () => _read(key));

  Future<Uint8List?> _read(String key) async {
    try {
      final root = await _openIndex();
      final name = _entries[key];
      if (name == null) return null;
      final file = File('${root.path}/$name');
      final bytes = await file.readAsBytes();
      await file.setLastModified(DateTime.now());
      _used[key] = DateTime.now();
      return bytes;
    } on Object {
      _entries.remove(key);
      _fileBytes -= _sizes.remove(key) ?? 0;
      _used.remove(key);
      return null;
    }
  }

  Future<void> write(
    String key,
    List<int> bytes, {
    CacheGeneration? generation,
  }) {
    if (bytes.isEmpty || bytes.length > maxBytes) return Future.value();
    final change = (key: key, bytes: bytes, generation: generation);
    final batch = _batch;
    if (batch != null && batch.length < 32) {
      batch.add(change);
      return _batchDone!;
    }
    final next = [change];
    final reads = _measured ? null : _ColdReads(next);
    final done = _serial(() async {
      if (identical(next, _batch)) {
        _batch = null;
        _batchDone = null;
      }
      await _writeBatch(next, reads);
    });
    _coldReads = reads;
    _batch = next;
    return _batchDone = done;
  }

  Future<void> _writeBatch(List<_Write> changes, _ColdReads? reads) async {
    try {
      final Directory root;
      try {
        root = await _openIndex();
        await reads?.drain();
        if (!_measured) await _measure(root, reads);
      } finally {
        if (identical(reads, _coldReads)) _coldReads = null;
        // Always settle admitted reads, including when the directory vanished.
        await reads?.drain();
      }
      final random = Random.secure();
      final replaced = <String>[];
      var changed = false;
      for (final change in changes) {
        final (:key, :bytes, :generation) = change;
        if (generation != null && !generation._allows(key, _generation)) {
          continue;
        }
        if (bytes.length > maxBytes) continue;
        final name =
            '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}${random.nextInt(1 << 32).toRadixString(16)}.bin';
        await File('${root.path}/$name').writeAsBytes(bytes, flush: true);
        if (_entries[key] case final old?) replaced.add(old);
        _entries[key] = name;
        _fileBytes += bytes.length - (_sizes[key] ?? 0);
        _sizes[key] = bytes.length;
        _used[key] = DateTime.now();
        changed = true;
      }
      if (!changed) return;
      await _index(root);
      for (final name in replaced) {
        final old = File('${root.path}/$name');
        if (await old.exists()) await old.delete();
      }
      await _trim(root);
    } on Object {
      // A disk failure cannot prevent online reading. Reopen the last index.
      _reset();
    }
  }

  void _reset() {
    _root = null;
    _entries.clear();
    _sizes.clear();
    _used.clear();
    _measured = false;
    _fileBytes = 0;
    _indexBytes = 0;
  }

  Future<Uint8List> load(
    String key,
    Future<Uint8List> Function(CancelToken) fetch, {
    bool waitForDisk = true,
    CancelToken? cancelToken,
  }) => _requests.run(key, (transport) async {
    final generation = _generation;
    final saved = await read(key);
    if (saved != null) return saved;
    if (transport.cancelError case final error?) throw error;
    final bytes = await fetch(transport);
    if (transport.cancelError case final error?) throw error;
    final saving = write(key, bytes, generation: generation);
    if (waitForDisk) {
      await saving;
    } else {
      unawaited(saving);
    }
    return bytes;
  }, reader: cancelToken);

  Future<Map<String, dynamic>?> readJson(String key) =>
      decode(key, (json) => json);

  Future<T?> decode<T>(
    String key,
    T Function(Map<String, dynamic>) decode,
  ) => _scheduleRead(key, () async {
    final bytes = await _read(key);
    if (bytes == null) return null;
    try {
      return decode(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
    } on Object {
      // Discard only the corrupt file, before any queued replacement runs.
      // Explicit invalidation also fences pending downloads, so avoid it here.
      await _discard(key, prefix: false);
      return null;
    }
  });

  Future<void> writeJson(
    String key,
    Map<String, Object?> value, {
    CacheGeneration? generation,
  }) => write(key, utf8.encode(jsonEncode(value)), generation: generation);

  Future<void> remove(String key) => _invalidate(key, prefix: false);
  Future<void> removePrefix(String prefix) => _invalidate(prefix, prefix: true);

  Future<void> _invalidate(String target, {required bool prefix}) {
    final next = CacheGeneration._();
    _generation._change = (key: target, prefix: prefix, next: next);
    _generation = next;
    // Detach before awaiting disk I/O so new reads never join a stale load.
    if (prefix) {
      _requests.removeWhere((key) => key.startsWith(target));
    } else {
      _requests.remove(target);
    }
    return _serial(() => _discard(target, prefix: prefix));
  }

  Future<void> _discard(String target, {required bool prefix}) async {
    try {
      final root = await _openIndex();
      final keys = prefix
          ? _entries.keys.where((key) => key.startsWith(target)).toList()
          : [target];
      final removed = <String>[];
      for (final key in keys) {
        final name = _entries.remove(key);
        if (name == null) continue;
        removed.add(name);
        _fileBytes -= _sizes.remove(key) ?? 0;
        _used.remove(key);
      }
      if (removed.isEmpty) return;
      await _index(root);
      for (final name in removed) {
        try {
          await File('${root.path}/$name').delete();
        } on FileSystemException {
          // Missing files are fine. Unindexed files are swept on next open.
        }
      }
    } on Object {
      // Cache I/O must not prevent rebuilding data from the network.
    }
  }

  Future<int> size() => _serial(() async {
    final measured = _measured;
    final root = await _openMeasured();
    if (!measured) {
      // The index itself may have been purged since the first read.
      final index = await File('${root.path}/index.json').stat();
      return _fileBytes +
          (index.type == FileSystemEntityType.file ? index.size : 0);
    }
    if (_entries.length >= 128) return _physicalSize(root.path);
    var size = 0;
    await for (final file in root.list(followLinks: false)) {
      if (file is File) size += await file.length();
    }
    return size;
  });

  Future<void> resize(int bytes) => _serial(() async {
    if (bytes < cacheGigabyte || bytes > 10 * cacheGigabyte) {
      throw ArgumentError.value(bytes, 'bytes');
    }
    maxBytes = bytes;
    await _trim(await _openMeasured());
  });

  Future<void> _trim(Directory root) async {
    if (_fileBytes + _indexBytes <= maxBytes) return;
    final keys = _entries.keys.toList()
      ..sort((a, b) => _used[a]!.compareTo(_used[b]!));
    // Include the index in the disk budget too.
    for (final key in keys) {
      if (_fileBytes + _indexBytes <= maxBytes) break;
      if (_pins.containsKey(key)) continue;
      final file = File('${root.path}/${_entries[key]}');
      if (await file.exists()) await file.delete();
      _entries.remove(key);
      _used.remove(key);
      _fileBytes -= _sizes.remove(key) ?? 0;
    }
    await _index(root);
  }

  Future<void> clear() {
    _clearRevision++;
    _generation = CacheGeneration._();
    _requests.clear();
    _reload.clear();
    return _serial(() async {
      final root = await _openIndex();
      await root.delete(recursive: true);
      _reset();
    });
  }
}

/// Only the public catalog transport may share a URL across referring pages.
String publicImageKey(String url) => 'v1/public-image/$url';
String privateImageKey(String owner, String url) => 'v1/image/$owner/$url';

void protectCacheEntry(Ref ref, DiskCache? cache, String key) {
  if (cache == null) return;
  var active = true;
  unawaited(cache.pin(key));
  ref.onCancel(() {
    if (active) {
      active = false;
      unawaited(cache.unpin(key));
    }
  });
  ref.onResume(() {
    if (!active) {
      active = true;
      unawaited(cache.pin(key));
    }
  });
  ref.onDispose(() {
    if (active) {
      active = false;
      unawaited(cache.unpin(key));
    }
  });
}
