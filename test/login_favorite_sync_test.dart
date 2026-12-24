import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/site_favorites.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'auth_test.dart' show FakeSite, MemorySession, authenticated;
import 'support.dart';

class SyncFavorites extends SiteFavorites {
  SyncFavorites(super.auth, super.catalog);
  final kinds = <ContentKind>[];
  bool failActors = false;
  Completer<void>? blockMovies;

  @override
  Future<FavoriteBatch> Function(ContentKind) loginReader() => fetch;
  @override
  Future<FavoriteBatch> fetch(ContentKind kind) async {
    kinds.add(kind);
    if (kind == ContentKind.movie && blockMovies != null) {
      await blockMovies!.future;
    }
    if (failActors && kind == ContentKind.actress) {
      throw const CatalogFailure('暂不可用');
    }
    return (
      <CatalogItem>[
        if (blockMovies != null)
          CatalogItem(
            id: 'javbus:${kind.name}:123',
            kind: kind,
            title: '测试',
            subtitle: '',
            body: '',
          ),
      ],
      <String, String>{},
    );
  }
}

void main() {
  test('independent domains finish while movie refresh waits and never lose updates', () async {
    final auth = await authenticated(FakeSite(), MemorySession());
    addTearDown(auth.dispose);
    final catalog = TestCatalogRepository();
    final remote = SyncFavorites(auth, catalog)
      ..blockMovies = Completer<void>();
    final c = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        catalogProvider.overrideWithValue(catalog),
        localStoreProvider.overrideWithValue(MemoryStore()),
        siteFavoritesProvider.overrideWithValue(remote),
      ],
    );
    addTearDown(c.dispose);
    await c.read(profileProvider.future);
    await c.read(favoritesProvider.future);
    final controller = c.read(favoritesProvider.notifier);
    final movie = controller.refresh(kind: ContentKind.movie);
    final queued = controller.refresh(kind: ContentKind.movie);
    try {
      await controller
          .refresh(kind: ContentKind.post)
          .timeout(const Duration(seconds: 2));
      expect(remote.kinds, [ContentKind.movie, ContentKind.post]);
      expect(c.read(favoritesProvider).requireValue, {'javbus:post:123'});
    } finally {
      remote.blockMovies!.complete();
      await Future.wait([movie, queued]);
    }
    expect(c.read(favoritesProvider).requireValue, {
      'javbus:movie:123',
      'javbus:post:123',
    });
  });

  test('movie and actor use the same entry page during a login pass', () async {
    final site = FakeSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final count = site.calls.where((r) => r.uri.path == '/').length;
    final read = SiteFavorites(auth, TestCatalogRepository()).loginReader();
    expect((await read(ContentKind.movie)).$1, hasLength(2));
    expect((await read(ContentKind.actress)).$1, hasLength(1));
    expect(site.calls.where((r) => r.uri.path == '/'), hasLength(count + 1));
  });

  test('each successful login syncs all three once; verification and manual refresh stay separate', () async {
    final auth = await authenticated(FakeSite(), MemorySession());
    addTearDown(auth.dispose);
    final repository = TestCatalogRepository();
    final remote = SyncFavorites(auth, repository)..failActors = true;
    final container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        localStoreProvider.overrideWithValue(MemoryStore()),
        catalogProvider.overrideWithValue(repository),
        siteFavoritesProvider.overrideWithValue(remote),
      ],
    );
    addTearDown(container.dispose);
    final watch = container.listen(loginFavoriteSyncProvider, (_, _) {});
    addTearDown(watch.close);
    await container.read(profileProvider.future);
    await container.pump();
    final errors = await container.read(loginFavoriteSyncProvider.future);
    expect(remote.kinds, ContentKind.values);
    expect(errors.keys, [ContentKind.actress]);
    await auth.verify();
    await container.pump();
    await container.read(loginFavoriteSyncProvider.future);
    expect(remote.kinds, hasLength(3));
    await container
        .read(favoritesProvider.notifier)
        .refresh(kind: ContentKind.movie);
    expect(remote.kinds.last, ContentKind.movie);
    auth.expire();
    await container.pump();
    await auth.beginLogin();
    await auth.login(
      username: '虚构用户',
      password: 'fixture-password',
      captcha: 'DEMO',
    );
    await container.pump();
    await container.read(loginFavoriteSyncProvider.future);
    expect(remote.kinds, hasLength(7));
  });

  test(
    'verified restored session does not trigger login synchronization',
    () async {
      final vault = MemorySession(), site = FakeSite();
      final first = await authenticated(site, vault);
      first.dispose();
      final auth = AuthRepository(
        store: vault,
        client: site.transport(),
        loginClient: site.transport,
      );
      addTearDown(auth.dispose);
      await auth.initialize();
      await auth.verify();
      final repository = TestCatalogRepository();
      final remote = SyncFavorites(auth, repository);
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          localStoreProvider.overrideWithValue(MemoryStore()),
          catalogProvider.overrideWithValue(repository),
          siteFavoritesProvider.overrideWithValue(remote),
        ],
      );
      addTearDown(container.dispose);
      await container.read(profileProvider.future);
      await container.read(loginFavoriteSyncProvider.future);
      expect(remote.kinds, isEmpty);
    },
  );
}
