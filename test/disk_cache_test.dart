import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/disk_cache.dart';

void main() {
  late Directory root;
  late DiskCache cache;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('jnext-cache-test-');
    cache = DiskCache(() async => root, maxBytes: 2400);
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'batched writes respect read barriers and discard stale image saves',
    () async {
      final writes = [
        for (var i = 0; i < 64; i++) cache.write('same', [i]),
      ];
      final first = cache.read('same');
      final replacement = cache.write('same', [100]);
      await Future.wait([...writes, replacement]);
      expect(await first, [63]);
      expect(await cache.read('same'), [100]);
      await cache.load(
        'preview',
        () async => Uint8List.fromList([2]),
        waitForDisk: false,
      );
      await cache.clear();
      expect(await cache.read('preview'), isNull);
      expect(await cache.read('same'), isNull);
    },
  );

  test('persistent LRU touches reads and accounts for index bytes', () async {
    await cache.write('a', List.filled(1000, 1));
    await cache.write('b', List.filled(1000, 2));
    // Touching an old entry must make the other entry the next eviction.
    await cache.read('a');
    await cache.write('c', List.filled(1000, 3));
    expect(await cache.read('b'), isNull);
    expect(await cache.read('a'), hasLength(1000));
    expect(await cache.size(), lessThanOrEqualTo(2400));
    final reopened = DiskCache(() async => root, maxBytes: 2400);
    expect(await reopened.read('c'), List.filled(1000, 3));
  });

  test(
    'same URL coalesces downloads and restart uses disk without network',
    () async {
      var calls = 0;
      final result = Completer<Uint8List>();
      Future<Uint8List> load() {
        calls++;
        return result.future;
      }

      final key = publicImageKey('https://images.example.test/actor.png');
      final first = cache.load(key, load), second = cache.load(key, load);
      result.complete(Uint8List.fromList([1, 2, 3]));
      expect(await first, [1, 2, 3]);
      expect(await second, [1, 2, 3]);
      expect(calls, 1);
      expect(
        await DiskCache(() async => root)
            .load(key, () async => throw StateError('must not download')),
        [1, 2, 3],
      );
      expect(privateImageKey('a', 'x'), isNot(privateImageKey('b', 'x')));
    },
  );

  test(
    'clear fences late downloads and does not touch sibling user data',
    () async {
      final owned = Directory('${root.path}/content');
      cache = DiskCache(() async => owned);
      final collection = File('${root.path}/saved-image.gif');
      await collection.writeAsBytes([7]);
      final pending = Completer<Uint8List>();
      final load = cache.load('late', () => pending.future);
      await cache.read('barrier');
      await cache.clear();
      pending.complete(Uint8List.fromList([1]));
      await load;
      expect(await cache.read('late'), isNull);
      expect(await collection.readAsBytes(), [7]);
    },
  );

  test('active files survive pressure and are trimmed when released', () async {
    await cache.pin('a');
    await cache.pin('b');
    await cache.write('a', List.filled(1500, 1));
    await cache.write('b', List.filled(1500, 2));
    expect(await cache.read('a'), isNotNull);
    expect(await cache.read('b'), isNotNull);
    await cache.unpin('a');
    expect(await cache.read('a'), isNull);
    expect(await cache.size(), lessThanOrEqualTo(2400));
    await cache.unpin('b');
  });

  test(
    'corrupt metadata, missing files and system purge recover as misses',
    () async {
      await cache.writeJson('json', {'ok': true});
      expect(await cache.decode('json', (j) => j['missing'] as int), isNull);
      await root.delete(recursive: true);
      expect(await cache.read('json'), isNull);
      await cache.write('new', [4]);
      // The first write after a purge can be best-effort; subsequent access recovers.
      await cache.write('new', [4]);
      expect(await cache.read('new'), [4]);
    },
  );
  test('a failed decode cannot evict a queued replacement', () async {
    await cache.writeJson('row', {'old': true});
    final pending = cache.decode('row', (json) => json['value'] as int);
    await cache.writeJson('row', {'value': 2});
    expect(await pending, isNull);
    expect(await cache.readJson('row'), {'value': 2});
  });

  test('lowering the global limit trims existing files immediately', () async {
    cache = DiskCache(() async => root, maxBytes: 10 * cacheGigabyte);
    await cache.write('large', [1]);
    final file =
        await root.list().where((f) => f.path.endsWith('.bin')).first as File;
    final handle = await file.open(mode: FileMode.append);
    await handle.truncate(2 * cacheGigabyte);
    await handle.close();
    cache = DiskCache(() async => root, maxBytes: 10 * cacheGigabyte);
    await cache.resize(cacheGigabyte);
    expect(await cache.size(), lessThanOrEqualTo(cacheGigabyte));
    expect(await cache.read('large'), isNull);
  });
  test(
    'a prefix without saved files still invalidates an in-flight load',
    () async {
      final started = Completer<void>();
      final bytes = Completer<Uint8List>();
      final loading = cache.load('avatar/one', () {
        started.complete();
        return bytes.future;
      });
      await started.future;
      await cache.removePrefix('avatar/');
      bytes.complete(Uint8List.fromList([1]));
      await loading;
      expect(await cache.read('avatar/one'), isNull);
    },
  );

  test('removing one entry preserves an unrelated in-flight write', () async {
    await cache.write('a', [1]);
    final started = Completer<void>();
    final bytes = Completer<Uint8List>();
    final loading = cache.load('b', () {
      started.complete();
      return bytes.future;
    });
    await started.future;
    await cache.remove('a');
    bytes.complete(Uint8List.fromList([2]));
    await loading;
    expect(await cache.read('b'), [2]);
  });

  test('an older load cannot replace a fresh load of the same key', () async {
    final old = Completer<Uint8List>();
    final pending = cache.load('avatar/1', () => old.future);
    await cache.read('barrier');
    final removed = cache.removePrefix('avatar/');
    final fresh = cache.load('avatar/1', () async => Uint8List.fromList([2]));
    await removed;
    expect(await fresh, [2]);
    old.complete(Uint8List.fromList([1]));
    expect(await pending, [1]);
    expect(await cache.read('avatar/1'), [2]);
  });

  test(
    'snapshot invalidation follows exact keys and prefixes across restart',
    () async {
      final before = cache.generation;
      await cache.write('post/1', [1]);
      await cache.write('post/2', [2]);
      await cache.write('posts/1', [3]);
      await cache.removePrefix('post/');
      final after = cache.generation;
      await cache.remove('list');
      await cache.writeJson('post/3', {'n': 1}, generation: before);
      await cache.writeJson('list', {'n': 1}, generation: before);
      await cache.writeJson('list/1', {'n': 2}, generation: before);
      await cache.writeJson('post/4', {'n': 3}, generation: after);
      final reopened = DiskCache(() async => root);
      for (final key in ['post/1', 'post/2', 'post/3', 'list']) {
        expect(await reopened.read(key), isNull);
      }
      expect(await reopened.read('posts/1'), [3]);
      expect(await reopened.readJson('list/1'), {'n': 2});
      expect(await reopened.readJson('post/4'), {'n': 3});
      await cache.clear();
      await cache.writeJson('posts/1', {'n': 4}, generation: before);
      expect(await cache.read('posts/1'), isNull);
    },
  );
}
