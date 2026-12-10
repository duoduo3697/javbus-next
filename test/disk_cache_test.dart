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
}
