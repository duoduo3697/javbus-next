import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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

class DiskCache {
  DiskCache(this.directory, {this.maxBytes = cacheGigabyte});
  final Future<Directory> Function() directory;
  int maxBytes;
  final _entries = <String, String>{};
  final _sizes = <String, int>{};
  final _used = <String, DateTime>{};
  int _indexBytes = 0, _fileBytes = 0;
  bool _measured = false;
  List<_Write>? _batch;
  Future<void>? _batchDone;
  final _requests = <String, Future<Uint8List>>{};
  final _pins = <String, int>{};
  final _reload = <String>{};
  Future<void> _pending = Future.value();
  Directory? _root;
  var _generation = CacheGeneration._();
  CacheGeneration get generation => _generation;
  Future<void> reloadImage(String key) async {
    await remove(key);
    _reload.add(key);
  }

  bool consumeReload(String key) => _reload.remove(key);

  Future<void> pin(String key) => _serial(() async {
    _pins[key] = (_pins[key] ?? 0) + 1;
    final name = _entries[key];
    if (name != null) {
      try {
        await File('${(await _open(measure: false)).path}/$name')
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

  Future<T> _serial<T>(Future<T> Function() action) {
    // Reads, invalidations and budget changes are ordering barriers.
    _batch = null;
    _batchDone = null;
    final result = _pending.then((_) => action());
    _pending = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Directory> _open({bool measure = true}) async {
    final root = await _openIndex();
    if (measure && !_measured) await _measure(root);
    return root;
  }

  Future<Directory> _openIndex() async {
    if (_root != null) return _root!;
    final root = await directory();
    await root.create(recursive: true);
    try {
      final data = await File('${root.path}/index.json').readAsBytes();
      final json = jsonDecode(utf8.decode(data)) as Map;
      _indexBytes = data.length;
      for (final entry in json.entries) {
        if (entry.key is String &&
            entry.value is String &&
            RegExp(r'^[0-9a-f]+\.bin$').hasMatch(entry.value as String)) {
          _entries[entry.key as String] = entry.value as String;
        }
      }
    } on Object {
      // An absent or damaged index is regenerable, never a business-data error.
    }
    _root = root;
    return root;
  }

  // Opening a single cached image must not stat the entire library. Reconcile
  // physical sizes before the first mutation, eviction or explicit size query.
  Future<void> _measure(Directory root) async {
    final owned = _entries.values.toSet();
    await for (final file in root.list(followLinks: false)) {
      if (file is File &&
          file.uri.pathSegments.last != 'index.json' &&
          !owned.contains(file.uri.pathSegments.last)) {
        await file.delete();
      }
    }
    _sizes.clear();
    _fileBytes = 0;
    var dirty = false;
    for (final entry in _entries.entries.toList()) {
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
    }
    if (dirty) await _index(root);
    _measured = true;
    await _trim(root);
  }

  Future<void> _index(Directory root) async {
    final part = File('${root.path}/index.part');
    final data = jsonEncode(_entries);
    await part.writeAsString(data, flush: true);
    await part.rename('${root.path}/index.json');
    _indexBytes = utf8.encode(data).length;
  }

  Future<Uint8List?> read(String key) => _serial(() => _read(key));

  Future<Uint8List?> _read(String key) async {
    try {
      final root = await _open(measure: false);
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
    final done = _serial(() async {
      if (identical(next, _batch)) {
        _batch = null;
        _batchDone = null;
      }
      await _writeBatch(next);
    });
    _batch = next;
    return _batchDone = done;
  }

  Future<void> _writeBatch(List<_Write> changes) async {
    try {
      final root = await _open();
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
    Future<Uint8List> Function() fetch, {
    bool waitForDisk = true,
  }) {
    final existing = _requests[key];
    if (existing != null) return existing;
    final generation = _generation;
    late final Future<Uint8List> request;
    request =
        (() async {
          final saved = await read(key);
          if (saved != null) return saved;
          final bytes = await fetch();
          final saving = write(key, bytes, generation: generation);
          if (waitForDisk) {
            await saving;
          } else {
            unawaited(saving);
          }
          return bytes;
        })().whenComplete(() {
          if (identical(_requests[key], request)) _requests.remove(key);
        });
    return _requests[key] = request;
  }

  Future<Map<String, dynamic>?> readJson(String key) =>
      decode(key, (json) => json);

  Future<T?> decode<T>(
    String key,
    T Function(Map<String, dynamic>) decode,
  ) => _serial(() async {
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
      _requests.removeWhere((key, _) => key.startsWith(target));
    } else {
      _requests.remove(target);
    }
    return _serial(() => _discard(target, prefix: prefix));
  }

  Future<void> _discard(String target, {required bool prefix}) async {
    try {
      final root = await _open();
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
    final root = await _open();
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
    await _trim(await _open());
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
    _generation = CacheGeneration._();
    _requests.clear();
    _reload.clear();
    return _serial(() async {
      final root = await _open(measure: false);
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
