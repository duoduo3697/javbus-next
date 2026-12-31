import 'dart:async';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';

import 'javbus_test.dart' show FixtureAdapter, body, client, fixture, page;
import 'support.dart';

class _PausedClient extends JavbusClient {
  final reads = <Completer<JavbusPage>>[];
  @override
  Future<JavbusPage> get(
    Uri uri, {
    Uri? referer,
    bool allowLogin = false,
    MovieRange? movieRange,
    CancelToken? cancelToken,
  }) {
    final read = Completer<JavbusPage>();
    reads.add(read);
    return read.future;
  }
}

class _SlowStore extends MemoryStore {
  final started = Completer<void>();
  final resume = Completer<void>();
  @override
  Future<Map<String, String>> readRecords(Iterable<String> keys) async {
    started.complete();
    await resume.future;
    return super.readRecords(keys);
  }
}

void main() {
  const actor = 'javbus:actress:alpha';
  const works = FeedQuery(ContentKind.movie, filter: actor);
  const movie = 'javbus:movie:DEMO-001';
  const home = FeedQuery(ContentKind.movie);

  test(
    'actor profile and first works share only the matching pending page',
    () async {
      final adapter = FixtureAdapter((_) => body(fixture('actress')));
      final repo = JavbusCatalogRepository(
        MemoryStore(),
        client: client(adapter),
      );
      addTearDown(repo.client.close);
      final profile = repo.refreshDetail(actor);
      final all = repo.fetch(works, 0);
      final magnets = repo.fetch(
        const FeedQuery(
          ContentKind.movie,
          filter: actor,
          movieRange: MovieRange.magnet,
        ),
        0,
      );
      final info = (await profile)!.actressInfo!;
      expect(info.firstWorks!.items.first.id, (await all).items.first.id);
      expect((await magnets).items.first.id, movie);
      expect(
        adapter.calls.map((r) => r.headers['cookie']),
        unorderedEquals(['existmag=all', 'existmag=mag']),
      );
      await repo.fetch(works, 0);
      expect(adapter.calls, hasLength(3));
    },
  );

  test(
    'overlapping film detail consumers keep independent resource retries',
    () async {
      final adapter = FixtureAdapter((_) => body(fixture('detail')));
      final repo = JavbusCatalogRepository(
        MemoryStore(),
        client: client(adapter),
      );
      addTearDown(repo.client.close);
      final items = await Future.wait([
        repo.refreshDetail(movie),
        repo.refreshDetail(movie),
      ]);
      expect(adapter.calls, hasLength(1));
      for (final item in items) {
        await expectLater(
          repo.fetchResources(item!),
          throwsA(isA<CatalogFailure>()),
        );
      }
      expect(adapter.calls, hasLength(1));
      await expectLater(
        repo.fetchResources(items.first!),
        throwsA(isA<CatalogFailure>()),
      );
      expect(adapter.calls, hasLength(2));
    },
  );

  test(
    'a failed list read fans out once and does not block a fresh retry',
    () async {
      final adapter = FixtureAdapter((_) => body('unavailable', status: 503));
      final repo = JavbusCatalogRepository(
        MemoryStore(),
        client: client(adapter),
      );
      addTearDown(repo.client.close);
      Future<void> failed() =>
          expectLater(repo.fetch(home, 0), throwsA(isA<CatalogFailure>()));
      await Future.wait(List.generate(12, (_) => failed()));
      expect(adapter.calls, hasLength(1));
      await failed();
      expect(adapter.calls, hasLength(2));
    },
  );

  test('replacing the same account discards a late result without dropping its successor', () async {
    final transport = _PausedClient()..accountOwner = 'fixture';
    addTearDown(transport.close);
    final repo = JavbusCatalogRepository(MemoryStore(), client: transport);
    final old = expectLater(
      repo.fetch(home, 0),
      throwsA(isA<CatalogFailure>()),
    );
    transport.replaceCookies(DefaultCookieJar(), owner: 'fixture');
    final current = repo.fetch(home, 0);
    expect(transport.reads, hasLength(2));
    transport.reads.first.complete(page(fixture('list')));
    await old;
    expect(repo.find(movie), isNull);
    final joined = repo.fetch(home, 0);
    expect(transport.reads, hasLength(2));
    transport.reads.last.complete(page(fixture('list')));
    expect((await current).items.first.id, (await joined).items.first.id);
  });

  test(
    'cache clearing, different pages and favorite changes split reads',
    () async {
      final root = await Directory.systemTemp.createTemp('catalog-reads-');
      addTearDown(() => root.delete(recursive: true));
      final cache = DiskCache(() async => root);
      final transport = _PausedClient();
      addTearDown(transport.close);
      final repo = JavbusCatalogRepository(
        MemoryStore(),
        client: transport,
        cache: cache,
      );
      final pending = [repo.fetch(home, 0)];
      await cache.clear();
      pending.add(repo.fetch(home, 0));
      transport.favoriteRevision++;
      pending.add(repo.fetch(home, 0));
      pending.add(
        repo.fetch(home, 1, pageUrl: Uri.parse('$javbusOrigin/page/7')),
      );
      expect(transport.reads, hasLength(4));
      for (final read in transport.reads.take(3)) {
        read.complete(page(fixture('list')));
      }
      transport.reads.last.complete(
        page(fixture('list').replaceAll('/page/7', '/page/8'), path: '/page/7'),
      );
      await Future.wait(pending);
    },
  );

  test('a session change during a summary lookup cannot send an old request under a new user', () async {
    final store = _SlowStore();
    final adapter = FixtureAdapter((_) => body(fixture('detail')));
    final repo = JavbusCatalogRepository(store, client: client(adapter));
    addTearDown(repo.client.close);
    final result = expectLater(
      repo.refreshDetail(movie),
      throwsA(isA<CatalogFailure>()),
    );
    await store.started.future;
    repo.client.replaceCookies(DefaultCookieJar(), owner: 'other');
    store.resume.complete();
    await result;
    expect(adapter.calls, isEmpty);
  });
}
