import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/site_favorites.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'auth_test.dart'
    show ActorFallbackSite, MemorySession, authenticated, moviePage;
import 'javbus_test.dart' show body;
import 'support.dart';

class _ActorSite extends ActorFallbackSite {
  ResponseBody? known;
  void Function()? onSearch;

  @override
  ResponseBody respond(RequestOptions r) {
    if (r.uri.path.startsWith('/search/')) onSearch?.call();
    if (r.uri.path == '/DEMO-001' && known != null) return known!;
    return super.respond(r);
  }

  List<String> get requests => [
    for (final r in calls)
      if (r.uri.path.startsWith('/DEMO-') ||
          r.uri.path.startsWith('/star/') ||
          r.uri.path.startsWith('/search/'))
        r.uri.path.startsWith('/search/') ? 'search' : r.uri.path,
  ];
}

void main() {
  const actor = CatalogItem(
    id: 'javbus:actress:alpha',
    kind: ContentKind.actress,
    title: '林间',
    subtitle: '',
    body: '',
  );
  const sourceKey = 'v1/actor-source/javbus:user:42/javbus:actress:alpha';
  const discovery = ['/star/alpha', '/DEMO-002', 'search', '/DEMO-001'];
  late Directory root;
  late DiskCache cache;
  late _ActorSite site;
  late AuthRepository auth;

  SiteFavorites open({AuthRepository? session, DiskCache? disk}) {
    final current = session ?? auth;
    final store = MemoryStore();
    final providers = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(current),
        diskCacheProvider.overrideWithValue(disk ?? cache),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(
          JavbusCatalogRepository(store, client: current.client),
        ),
      ],
    );
    addTearDown(providers.dispose);
    return providers.read(siteFavoritesProvider)!;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('actor-lookup-');
    addTearDown(() => root.delete(recursive: true));
    cache = DiskCache(() async => root);
    site = _ActorSite();
    auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
  });

  test(
    'restart verifies one film again and sees an external favorite change',
    () async {
      expect(await open().status(actor), isFalse);
      expect(site.requests, discovery);
      site.actress = true;
      final reopened = DiskCache(() async => root);
      expect(await open(disk: reopened).status(actor), isTrue);
      expect(site.requests.skip(discovery.length), ['/DEMO-001']);
      expect(await reopened.readJson(sourceKey), {'movie': 'DEMO-001'});
      expect(site.posts, 0);
    },
  );

  test('fast first work does not add a disk entry', () async {
    site.firstFilmResponse = body(moviePage());
    expect(await open().status(actor), isFalse);
    expect(await cache.readJson(sourceKey), isNull);
    expect(site.requests, ['/star/alpha', '/DEMO-002']);
  });

  test('actor sources stay scoped to the verified account', () async {
    await open().status(actor);
    final other = _ActorSite()..uid = '77';
    final session = await authenticated(other, MemorySession());
    addTearDown(session.dispose);
    expect(await open(session: session).status(actor), isFalse);
    expect(other.requests, discovery);
    expect(await cache.readJson(sourceKey), {'movie': 'DEMO-001'});
  });

  test('session expiry while opening the cache stops the lookup', () async {
    await open().status(actor);
    final reopened = DiskCache(() async {
      await auth.expire();
      return root;
    });
    await expectLater(
      open(disk: reopened).status(actor),
      throwsA(isA<CatalogFailure>()),
    );
    expect(site.requests, discovery);
    expect(site.posts, 0);
  });

  test('an unavailable cache does not prevent online verification', () async {
    final unavailable = DiskCache(
      () async => throw const FileSystemException(),
    );
    expect(await open(disk: unavailable).status(actor), isFalse);
    expect(site.requests, discovery);
    expect(site.posts, 0);
  });

  test(
    'an exhausted search discards a dead source without submitting',
    () async {
      await open().status(actor);
      site.missingAll = true;
      await expectLater(
        open().set(actor, true),
        throwsA(isA<CatalogFailure>()),
      );
      expect(await cache.readJson(sourceKey), isNull);
      expect(site.posts, 0);
    },
  );

  test(
    'a stale hint with another actor falls back once and is replaced',
    () async {
      await open().status(actor);
      site.known = body(
        moviePage(actress: true).replaceAll('/star/alpha', '/star/other'),
      );
      site.firstFilmResponse = body(moviePage());
      expect(await open().status(actor), isFalse);
      expect(site.requests.skip(discovery.length), [
        '/DEMO-001',
        '/star/alpha',
        '/DEMO-002',
      ]);
      expect(await cache.readJson(sourceKey), {'movie': 'DEMO-002'});
      expect(site.posts, 0);
    },
  );

  test('restricted source stops before fallback or a toggle', () async {
    await open().status(actor);
    site.known = body('', status: 429);
    await expectLater(
      open().set(actor, true),
      throwsA(
        isA<CatalogFailure>().having(
          (error) => error.kind,
          'kind',
          CatalogFailureKind.rateLimited,
        ),
      ),
    );
    expect(site.requests.skip(discovery.length), ['/DEMO-001']);
    expect(site.posts, 0);
  });

  test(
    'a stored hint never replaces a fresh control or post-write readback',
    () async {
      await open().status(actor);
      await open().set(actor, true);
      expect(site.requests.skip(discovery.length), ['/DEMO-001', '/DEMO-001']);
      expect(site.actress, isTrue);
      expect(site.posts, 1);
    },
  );

  test('an invalid stored code cannot choose a different route', () async {
    await cache.writeJson(sourceKey, {'movie': 'DEMO-001?from=untrusted'});
    expect(await open().status(actor), isFalse);
    expect(site.requests, discovery);
    expect(await cache.readJson(sourceKey), {'movie': 'DEMO-001'});
  });

  test(
    'clearing during search fences the late hint in memory and on disk',
    () async {
      final remote = open();
      late Future<void> clearing;
      site.onSearch = () => clearing = cache.clear();
      expect(await remote.status(actor), isFalse);
      await clearing;
      expect(await cache.readJson(sourceKey), isNull);
      site.onSearch = null;
      expect(await remote.status(actor), isFalse);
      expect(site.requests, [...discovery, ...discovery]);
      expect(await cache.readJson(sourceKey), {'movie': 'DEMO-001'});
      await cache.clear();
      expect(await remote.status(actor), isFalse);
      expect(site.requests, [...discovery, ...discovery, ...discovery]);
    },
  );
}
