import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/actor_browse.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';

import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'support.dart';

class ActorBrowseSite extends SupplementSite {
  bool malformed = false;
  Completer<ResponseBody>? actorResponse;
  Map<String, dynamic> actor(int i) => {
    'id': 'actor$i',
    'name': '虚构演员 $i',
    'avatar_url': 'https://tp.mllsh.com/actor$i.jpg',
    'videos_count': 3,
  };
  Map<String, dynamic> get recommendation => {
    'new_actors': [for (var i = 1; i <= 9; i++) actor(i)],
    'monthly_actors': [
      for (final i in [7, 11, 15, 20, 21, 23, 25, 28, 30]) actor(i),
    ],
    'recommend_actors': [for (var i = 10; i <= 35; i++) actor(i)],
  };
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (denied || offline || r.uri.path == '/api/v1/users') {
      return super.respond(r);
    }
    if (r.uri.path == '/api/v1/actors/recommend') {
      return actorResponse?.future ??
          jsonBody(malformed ? {'new_actors': []} : recommendation);
    }
    if (r.uri.path == '/api/v1/rankings/actors') {
      return jsonBody({
        'actors': [for (var i = 1; i <= 30; i++) actor(i)],
      });
    }
    if (r.uri.path.startsWith('/api/v1/actors/')) {
      final i = int.parse(r.uri.path.split('/').last.substring(5));
      return jsonBody({'actor': actor(i), 'has_collected': false});
    }
    return super.respond(r);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('recommendations retain group order and identity, separate from numeric monthly ranking', () async {
    final f = await supplement(fixture: ActorBrowseSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final rec = await repo.fetchActorBrowse(ActorBrowseMode.recommendations);
    expect(rec.groups[ActorGroup.newcomers], hasLength(9));
    expect(rec.groups[ActorGroup.recommended], hasLength(26));
    expect(rec.monthly.first.id, 'javdb:actress:actor7:0');
    expect(rec.monthly.last.id, 'javdb:actress:actor30:0');
    final full = await repo.fetchActorBrowse(ActorBrowseMode.monthly);
    expect(full.monthly, hasLength(30));
    expect(full.monthly.first.id, 'javdb:actress:actor1:0');
    expect(
      full.monthly.where((item) => item.id == rec.monthly.first.id),
      hasLength(1),
    );
    final request = f.site.adapter.calls.last;
    expect(request.uri.queryParameters['type'], '0');
    expect(request.uri.queryParameters.containsKey('period'), false);
    expect(f.site.adapter.calls.every((r) => r.method == 'GET'), true);
    expect(ActorGroup.recommended.label, '推荐');
    await expectLater(
      repo.fetchActorBrowse(ActorBrowseMode.directory),
      throwsArgumentError,
    );
  });

  test('the shared bounded cache separates modes and accounts and preserves summaries', () async {
    final dir = await Directory.systemTemp.createTemp('jnext-actor-cache-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = DiskCache(() async => dir);
    final site = ActorBrowseSite(),
        f = await supplement(fixture: ActorBrowseSite());
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
      cache: cache,
    );
    addTearDown(repo.dispose);
    await repo.fetchActorBrowse(ActorBrowseMode.recommendations);
    expect(await repo.cachedActorBrowse(ActorBrowseMode.monthly), null);
    final before = f.site.adapter.calls.length;
    final saved = (await repo.cachedActorBrowse(
      ActorBrowseMode.recommendations,
    ))!;
    expect(
      saved.groups[ActorGroup.newcomers]!.first.actressInfo!.fields['作品总数'],
      '3',
    );
    expect(f.site.adapter.calls.length, before);
    final other = await supplement(fixture: site..user = '202');
    final otherRepo = SupplementCatalog(
      TestCatalogRepository(),
      other.session,
      MemoryStore(),
      cache: cache,
    );
    addTearDown(otherRepo.dispose);
    expect(
      await otherRepo.cachedActorBrowse(ActorBrowseMode.recommendations),
      null,
    );
  });

  test('malformed recommendations are errors and never replace the last full snapshot', () async {
    final site = ActorBrowseSite();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    final controller = ActorBrowseController(
      cached: () async => null,
      fetch: () => repo.fetchActorBrowse(ActorBrowseMode.recommendations),
    );
    addTearDown(controller.dispose);
    await controller.restore();
    final saved = controller.data;
    site.malformed = true;
    await controller.refresh();
    expect(controller.error, isNotNull);
    expect(controller.data, same(saved));
    site.malformed = false;
    await controller.refresh();
    expect(controller.error, null);
    expect(controller.data!.monthly, hasLength(9));
  });

  test('account change rejects a late recommendation response', () async {
    final site = ActorBrowseSite(),
        f = await supplement(fixture: ActorBrowseSite());
    final active = f.site as ActorBrowseSite;
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    active.actorResponse = Completer<ResponseBody>();
    final request = repo.fetchActorBrowse(ActorBrowseMode.recommendations);
    final rejected = expectLater(request, throwsA(isA<CatalogAccessFailure>()));
    await Future<void>.delayed(Duration.zero);
    await f.session.logout();
    active.actorResponse!.complete(jsonBody(site.recommendation));
    await rejected;
  });

  test('cached preview survives network failure; repeated refresh and disposed work do not publish', () async {
    final item = SupplementCatalog.actor({'id': 'one', 'name': '虚构'}, zone: 0);
    final saved = ActorBrowseData({
      ActorGroup.monthly: [item],
    });
    final pending = Completer<ActorBrowseData>();
    var calls = 0, notices = 0;
    final controller = ActorBrowseController(
      cached: () async => saved,
      fetch: () {
        calls++;
        return pending.future;
      },
    )..addListener(() => notices++);
    final restoring = controller.restore();
    await Future<void>.delayed(Duration.zero);
    expect(controller.data, same(saved));
    await controller.refresh();
    expect(calls, 1);
    pending.completeError(const CatalogNetworkFailure('offline'));
    await restoring;
    expect(controller.data, same(saved));
    expect(controller.error, isA<CatalogNetworkFailure>());
    controller.dispose();
    final previous = notices;
    await controller.refresh();
    expect(notices, previous);
  });
}
