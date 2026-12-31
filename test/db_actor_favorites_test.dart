import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/javdb_models.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/supplement_favorites.dart';
import 'package:jnext/features/javdb/supplement_favorite_button.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'db_actor_profile_test.dart' show ActorProfileSite, actorData;
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'support.dart';

class ActorCollectionSite extends ActorProfileSite {
  bool selected = false, omitStatus = false, wrongId = false;
  bool loseReply = false, ignoreWrite = false, failPage = false;
  Completer<ResponseBody>? pendingWrite;
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (r.uri.path.startsWith('/api/v1/actors/extra')) {
      return jsonBody({
        'actor': {...actorData(), 'id': r.uri.pathSegments.last},
        'has_collected': false,
      });
    }
    if (r.uri.path == '/api/v1/actors/person/collect_actions') {
      expect(r.method, 'POST');
      expect(r.data, isA<FormData>());
      final name = (r.data as FormData).fields
          .singleWhere((f) => f.key == 'name')
          .value;
      expect(name, anyOf('collect', 'uncollect'));
      if (!ignoreWrite) selected = name == 'collect';
      if (pendingWrite != null) return pendingWrite!.future;
      if (loseReply) {
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.receiveTimeout,
        );
      }
      return jsonBody({});
    }
    if (r.uri.path == '/api/v1/actors/person') {
      return jsonBody({
        'actor': {...actorData(), if (wrongId) 'id': 'someoneelse'},
        if (!omitStatus) 'has_collected': selected,
      });
    }
    if (r.uri.path == '/api/v1/users/collected_actors') {
      final page = r.uri.queryParameters['page'];
      if (failPage && page == '2') {
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        );
      }
      return jsonBody({
        'actors': selected && page == '1' ? [actorData(), actorData()] : [],
      });
    }
    return super.respond(r);
  }

  int get writes => adapter.calls
      .where(
        (r) => r.method == 'POST' && r.uri.path.endsWith('/collect_actions'),
      )
      .length;
}

class QueuedActorSite extends ActorCollectionSite {
  final full = Completer<void>(), release = Completer<void>();
  final reads = <String>[];

  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (!r.uri.path.startsWith('/api/v1/actors/extra')) return super.respond(r);
    reads.add(r.uri.pathSegments.last);
    if (reads.length == 3) full.complete();
    return release.future.then((_) => super.respond(r));
  }
}

void main() {
  test('queued actor reads follow the last listener and a new visit', () async {
    final site = QueuedActorSite();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final c = ProviderContainer(
      overrides: [
        supplementSessionProvider.overrideWithValue(f.session),
        catalogProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(c.dispose);
    final buttons = [
      for (var i = 0; i < 12; i++)
        supplementFavoriteProvider('javdb:actress:extra$i:0'),
    ];
    final page = [for (final button in buttons) c.listen(button, (_, _) {})];
    c.listen(buttons[8], (_, _) {});
    await site.full.future;
    for (final sub in page) {
      sub.close();
    }
    await c.pump();
    expect(buttons.where((button) => c.read(button.exists)), [buttons[8]]);
    c.listen(buttons.last, (_, _) {});
    expect(site.reads, hasLength(3));
    site.release.complete();
    for (final button in [buttons[8], buttons.last]) {
      expect(await c.read(button.future), (selected: false, editable: true));
    }
    expect(
      site.reads,
      unorderedEquals(['extra0', 'extra1', 'extra2', 'extra8', 'extra11']),
    );
  });

  test('queued actor reads cannot continue under a new session', () async {
    final site = QueuedActorSite();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final rejected = [
      for (var i = 0; i < 4; i++)
        expectLater(
          repo.actorSelected('javdb:actress:extra$i:0'),
          throwsA(isA<CatalogAccessFailure>()),
        ),
    ];
    await site.full.future;
    await f.session.logout();
    site.release.complete();
    await Future.wait(rejected);
    expect(site.reads, hasLength(3));
  });

  test(
    'updating one of four visible actors leaves other buttons alone',
    () async {
      final site = ActorCollectionSite(), store = MemoryStore();
      final f = await supplement(fixture: site);
      final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
      addTearDown(repo.dispose);
      final c = ProviderContainer(
        overrides: [
          supplementSessionProvider.overrideWithValue(f.session),
          catalogProvider.overrideWithValue(repo),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(c.dispose);
      await c.read(supplementActorsProvider.future);
      final buttons = [
        for (final id in ['person', 'extra1', 'extra2', 'extra3'])
          supplementFavoriteProvider('javdb:actress:$id:0'),
      ];
      for (final b in buttons) {
        c.listen(b, (_, _) {});
      }
      await Future.wait([for (final b in buttons) c.read(b.future)]);
      final count = site.adapter.calls.length;
      final actor = SupplementCatalog.actor(actorData(), zone: 3);
      for (final value in [true, false]) {
        await c.read(supplementActorsProvider.notifier).setActor(actor, value);
        await c.pump();
        expect((await c.read(buttons.first.future)).selected, value);
      }
      final calls = site.adapter.calls.skip(count);
      expect(calls.map((r) => r.method), [
        'GET',
        'POST',
        'GET',
        'GET',
        'POST',
        'GET',
      ]);
      expect(calls.any((r) => r.uri.path.contains('extra')), isFalse);
    },
  );

  test('implicit FC2 detail loads only the selected works range', () async {
    final site = ActorCollectionSite();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
      actorRange: (fc2) => fc2 ? MovieRange.magnet : MovieRange.all,
    );
    addTearDown(repo.dispose);
    final count = site.adapter.calls.length;
    final item = await repo.refreshDetail('javdb:actress:person');
    final calls = site.adapter.calls.skip(count);
    expect(calls.map((r) => r.uri.path), [
      '/api/v1/actors/person',
      '/api/v1/movies/tags',
    ]);
    expect(calls.last.uri.queryParameters['filter_by'], '3:a:person:m::');
    expect(item!.actressInfo!.worksRange, MovieRange.magnet);
    expect(item.actressInfo!.firstWorks, isNotNull);
  });

  test(
    'confirmed movie sync invalidates a visible stale review only on success',
    () async {
      final f = await supplement(), store = MemoryStore();
      final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
      addTearDown(repo.dispose);
      final c = ProviderContainer(
        overrides: [
          supplementSessionProvider.overrideWithValue(f.session),
          catalogProvider.overrideWithValue(repo),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(c.dispose);
      const id = 'javdb:movie:sample';
      final button = supplementFavoriteProvider(id);
      c.listen(button, (_, _) {});
      expect((await c.read(button.future)).selected, isFalse);
      await c.read(supplementSavedProvider.future);
      final sync = c.read(supplementSavedProvider.notifier);
      f.site.review = {'status': 'want_watch', 'id': '42'};
      f.site.failSavedPage = true;
      await expectLater(sync.refresh(), throwsA(isA<CatalogFailure>()));
      expect((await c.read(button.future)).selected, isFalse);
      f.site.failSavedPage = false;
      await sync.refresh();
      await c.pump();
      expect((await c.read(button.future)).selected, isTrue);
      f.site.review = null;
      await sync.refresh();
      await c.pump();
      expect((await c.read(button.future)).selected, isFalse);
    },
  );

  test('fresh actor detail provides one explicit status and never replaces write verification', () async {
    final site = ActorCollectionSite()..selected = true;
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    const id = 'javdb:actress:person:0';
    await repo.refreshDetail(id);
    final count = site.adapter.calls.length;
    expect(await repo.actorSelected(id), isTrue);
    expect(site.adapter.calls, hasLength(count));
    site.selected = false;
    expect(await repo.actorSelected(id), isFalse);
    expect(site.adapter.calls, hasLength(count + 1));
  });

  test('actor metadata refresh with a separate filtered feed never fetches default works', () async {
    final site = ActorCollectionSite();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final count = site.adapter.calls.length;
    final item = await repo.refreshDetail(
      'javdb:actress:person:0',
      includeActorWorks: false,
    );
    expect(item!.actressInfo!.firstWorks, isNull);
    expect(
      site.adapter.calls.skip(count).single.uri.path,
      '/api/v1/actors/person',
    );
  });

  test('sync and edits serialize; logout hides but retains the original actor cache', () async {
    final site = ActorCollectionSite(), store = MemoryStore();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final container = ProviderContainer(
      overrides: [
        supplementSessionProvider.overrideWithValue(f.session),
        catalogProvider.overrideWithValue(repo),
        localStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    await container.read(supplementActorsProvider.future);
    final controller = container.read(supplementActorsProvider.notifier);
    await Future.wait([
      controller.refresh(),
      controller.setActor(SupplementCatalog.actor(actorData(), zone: 1), true),
    ]);
    expect(container.read(supplementActorsProvider).requireValue, hasLength(1));
    expect(site.writes, 1);
    final owner = f.session.owner!;
    await f.session.logout();
    expect(await container.read(supplementActorsProvider.future), isEmpty);
    expect(await store.favorites(owner: owner), {'javdb:actress:person:0'});
    expect(await store.favorites(), isEmpty);
  });
  test('explicit actor add/remove is read back and shares one identity across zones', () async {
    final site = ActorCollectionSite(), store = MemoryStore();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    await repo.setActorFavorite(
      SupplementCatalog.actor(actorData(), zone: 1),
      true,
    );
    expect(site.writes, 1);
    expect(await store.favorites(owner: f.session.owner!), {
      'javdb:actress:person:0',
    });
    await repo.setActorFavorite(
      SupplementCatalog.actor(actorData(), zone: 3),
      true,
    );
    expect(site.writes, 1);
    final restored = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      store,
    );
    addTearDown(restored.dispose);
    final item = (await restored.summaries(['javdb:actress:person:0'])).single;
    expect(item.kind, ContentKind.actress);
    expect(item.title, '虚构演员');
    await repo.setActorFavorite(item, false);
    expect(site.writes, 2);
    expect(await store.favorites(owner: f.session.owner!), isEmpty);
  });

  test(
    'unknown write response is read once, never replayed or falsely saved',
    () async {
      final site = ActorCollectionSite()..loseReply = true;
      final f = await supplement(fixture: site), store = MemoryStore();
      final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
      addTearDown(repo.dispose);
      final item = SupplementCatalog.actor(actorData());
      await repo.setActorFavorite(item, true);
      expect(site.writes, 1);
      expect(await store.favorites(owner: f.session.owner!), hasLength(1));
      site.ignoreWrite = true;
      await expectLater(
        repo.setActorFavorite(item, false),
        throwsA(isA<CatalogFailure>()),
      );
      expect(site.writes, 2);
      expect(await store.favorites(owner: f.session.owner!), hasLength(1));
    },
  );

  test('unknown status or wrong identity prevents writes', () async {
    final site = ActorCollectionSite()..omitStatus = true;
    final f = await supplement(fixture: site), store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final item = SupplementCatalog.actor(actorData());
    await expectLater(
      repo.setActorFavorite(item, true),
      throwsA(isA<CatalogFailure>()),
    );
    site.omitStatus = false;
    site.wrongId = true;
    await expectLater(
      repo.setActorFavorite(item, true),
      throwsA(isA<CatalogAccessFailure>()),
    );
    expect(site.writes, 0);
  });

  test('actor sync de-duplicates, preserves movie favorites, and keeps old data on partial failure', () async {
    final site = ActorCollectionSite()..selected = true;
    final f = await supplement(fixture: site), store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final owner = f.session.owner!;
    await store.setFavorite(
      'javdb:movie:sample',
      true,
      owner: owner,
      summary: SupplementCatalog.movie(site.movie()),
    );
    final container = ProviderContainer(
      overrides: [
        supplementSessionProvider.overrideWithValue(f.session),
        catalogProvider.overrideWithValue(repo),
        localStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    await container.read(supplementActorsProvider.future);
    await container.read(supplementActorsProvider.notifier).refresh();
    expect(
      container.read(supplementActorsProvider).requireValue.map((a) => a.id),
      ['javdb:actress:person:0'],
    );
    expect(await store.favorites(owner: owner), hasLength(2));
    site.failPage = true;
    await expectLater(
      container.read(supplementActorsProvider.notifier).refresh(),
      throwsA(isA<CatalogFailure>()),
    );
    expect(await store.favorites(owner: owner), hasLength(2));
    expect(container.read(supplementActorsProvider).requireValue, hasLength(1));
    site.failPage = false;
    await container
        .read(supplementActorsProvider.notifier)
        .setActor(SupplementCatalog.actor(actorData(), zone: 1), false);
    expect(container.read(supplementActorsProvider).requireValue, isEmpty);
    expect(await store.favorites(owner: owner), {'javdb:movie:sample'});
  });

  test('session change during a write cannot persist it into another account or guest', () async {
    final site = ActorCollectionSite()
      ..pendingWrite = Completer<ResponseBody>();
    final f = await supplement(fixture: site), store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final owner = f.session.owner!;
    final future = repo.setActorFavorite(
      SupplementCatalog.actor(actorData()),
      true,
    );
    final rejected = expectLater(future, throwsA(isA<CatalogAccessFailure>()));
    for (var i = 0; i < 50 && site.writes == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(site.writes, 1);
    await f.session.logout();
    site.pendingWrite!.complete(jsonBody({}));
    await rejected;
    expect(await store.favorites(owner: owner), isEmpty);
    expect(await store.favorites(), isEmpty);
    expect(
      javdbActorCollectionId('javdb:actress:person:4'),
      'javdb:actress:person:0',
    );
  });
}
