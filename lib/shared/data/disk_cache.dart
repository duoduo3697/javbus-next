import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One application-wide budget. Cache files contain no session credentials.
final diskCacheProvider = Provider<DiskCache?>((ref) => null);
const cacheGigabyte = 1024 * 1024 * 1024;

class DiskCache {
  DiskCache(this.directory, {this.maxBytes = cacheGigabyte});
  final Future<Directory> Function() directory;
  int maxBytes;
  final _entries = <String, String>{};
  final _sizes = <String, int>{};
  final _used = <String, DateTime>{};
  int _indexBytes = 0;
  final _requests = <String, Future<Uint8List>>{};
  final _pins = <String, int>{};
  final _reload = <String>{};
  Future<void> _pending = Future.value();
  Directory? _root;
  int _generation = 0;
  int get generation => _generation;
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
        await File('${(await _open()).path}/$name')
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
      if (_root != null) await _trim(_root!);
    } on Object {
      /* Retry trimming on the next write. */
    }
  });

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Directory> _open() async {
    if (_root != null) return _root!;
    final root = await directory();
    await root.create(recursive: true);
    try {
      final json = jsonDecode(
        await File('${root.path}/index.json').readAsString(),
      ) as Map;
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
    final owned = _entries.values.toSet();
    await for (final file in root.list(followLinks: false)) {
      if (file is File &&
          file.uri.pathSegments.last != 'index.json' &&
          !owned.contains(file.uri.pathSegments.last)) {
        await file.delete();
      }
    }
    _root = root;
    for (final entry in _entries.entries.toList()) {
      final stat = await File('${root.path}/${entry.value}').stat();
      if (stat.type == FileSystemEntityType.file) {
        _sizes[entry.key] = stat.size;
        _used[entry.key] = stat.modified;
      } else {
        _entries.remove(entry.key);
      }
    }
    await _index(root);
    await _trim(root);
    return root;
  }

  Future<void> _index(Directory root) async {
    final part = File('${root.path}/index.part');
    final data = jsonEncode(_entries);
    await part.writeAsString(data, flush: true);
    await part.rename('${root.path}/index.json');
    _indexBytes = utf8.encode(data).length;
  }

  Future<Uint8List?> read(String key) => _serial(() async {
    try {
      final root = await _open();
      final name = _entries[key];
      if (name == null) return null;
      final file = File('${root.path}/$name');
      final bytes = await file.readAsBytes();
      await file.setLastModified(DateTime.now());
      _used[key] = DateTime.now();
      return bytes;
    } on Object {
      _entries.remove(key);
      _sizes.remove(key);
      _used.remove(key);
      return null;
    }
  });

  Future<void> write(
    String key,
    List<int> bytes, {
    int? generation,
  }) => _serial(() async {
    if (generation != null && generation != _generation) return;
    if (bytes.isEmpty || bytes.length > maxBytes) return;
    try {
      final root = await _open();
      final random = Random.secure();
      final name =
          '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}${random.nextInt(1 << 32).toRadixString(16)}.bin';
      final file = File('${root.path}/$name');
      await file.writeAsBytes(bytes, flush: true);
      final previous = _entries[key];
      _entries[key] = name;
      _sizes[key] = bytes.length;
      _used[key] = DateTime.now();
      await _index(root);
      if (previous != null) {
        final old = File('${root.path}/$previous');
        if (await old.exists()) await old.delete();
      }
      await _trim(root);
    } on Object {
      // Disk full or a system-purged directory must not prevent online reading.
      _root = null;
      _entries.clear();
      _sizes.clear();
      _used.clear();
    }
  });

  Future<Uint8List> load(String key, Future<Uint8List> Function() fetch) {
    final existing = _requests[key];
    if (existing != null) return existing;
    final generation = _generation;
    late final Future<Uint8List> request;
    request =
        (() async {
          final saved = await read(key);
          if (saved != null) return saved;
          final bytes = await fetch();
          await write(key, bytes, generation: generation);
          return bytes;
        })().whenComplete(() {
          if (identical(_requests[key], request)) _requests.remove(key);
        });
    return _requests[key] = request;
  }

  Future<Map<String, dynamic>?> readJson(String key) async {
    final bytes = await read(key);
    if (bytes == null) return null;
    try {
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } on Object {
      await remove(key);
      return null;
    }
  }

  Future<T?> decode<T>(
    String key,
    T Function(Map<String, dynamic>) decode,
  ) async {
    final json = await readJson(key);
    if (json == null) return null;
    try {
      return decode(json);
    } on Object {
      await remove(key);
      return null;
    }
  }

  Future<void> writeJson(
    String key,
    Map<String, Object?> value, {
    int? generation,
  }) => write(key, utf8.encode(jsonEncode(value)), generation: generation);

  Future<void> remove(String key) {
    _generation++;
    _requests.remove(key);
    return _serial(() async {
      try {
        final root = await _open();
        final name = _entries.remove(key);
        _sizes.remove(key);
        _used.remove(key);
        await _index(root);
        if (name != null) {
          final file = File('${root.path}/$name');
          if (await file.exists()) await file.delete();
        }
      } on Object {
        /* Missing cache files are already invalidated. */
      }
    });
  }

  Future<void> removePrefix(String prefix) async {
    final keys = await _serial(() async {
      try {
        await _open();
        return _entries.keys.where((key) => key.startsWith(prefix)).toList();
      } on Object {
        return <String>[];
      }
    });
    for (final key in keys) {
      await remove(key);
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
    var size = _sizes.values.fold<int>(0, (sum, value) => sum + value);
    if (size + _indexBytes <= maxBytes) return;
    final keys = _entries.keys.toList()
      ..sort((a, b) => _used[a]!.compareTo(_used[b]!));
    // Include the index in the disk budget too.
    for (final key in keys) {
      if (size + _indexBytes <= maxBytes) break;
      if (_pins.containsKey(key)) continue;
      final file = File('${root.path}/${_entries[key]}');
      if (await file.exists()) await file.delete();
      _entries.remove(key);
      _used.remove(key);
      size -= _sizes.remove(key) ?? 0;
    }
    await _index(root);
  }

  Future<void> clear() {
    _generation++;
    _requests.clear();
    _reload.clear();
    return _serial(() async {
      final root = await _open();
      await root.delete(recursive: true);
      _entries.clear();
      _sizes.clear();
      _used.clear();
      _root = null;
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
