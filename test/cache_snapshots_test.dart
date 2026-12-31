import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/forum_thread_controller.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';

import 'dart:typed_data';

import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/state/feed_controller.dart';

import 'package:jnext/features/search/movie_search_controller.dart';

import 'package:jnext/features/javdb/supplement_catalog.dart';

import 'supplement_test.dart' show supplement;
import 'support.dart';
import 'javbus_test.dart' show client, fixture, body, FixtureAdapter;
import 'forum_live_test.dart' show ForumFixtureSite;

class SnapshotForum implements ForumReadRepository, ForumSnapshots {
  final pending = Completer<ForumThreadPage>();
  ForumThreadPage get saved => ForumThreadPage(
    const CatalogItem(
      id: 'javbus:post:101',
      kind: ContentKind.post,
      title: '旧标题',
      subtitle: '',
      body: '',
    ),
    const [
      ForumReply(id: '201', author: '作者', body: '旧正文', floor: 1),
      ForumReply(id: '202', author: '回复者', body: '已删除回复', floor: 2),
    ],
    uri: Uri.parse(
      'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
    ),
  );
  @override
  Future<ForumThreadPage?> cachedThread(String id, {Uri? pageUrl}) async =>
      saved;
  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) => pending.future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class SnapshotFeed extends TestCatalogRepository implements CatalogSnapshots {
  final pending = Completer<ContentPage>();
  @override
  Future<ContentPage?> cachedFeed(
    FeedQuery query,
    int page, {
    Uri? pageUrl,
  }) async => const ContentPage([
    CatalogItem(
      id: 'old',
      kind: ContentKind.movie,
      title: '旧列表',
      subtitle: '',
      body: '',
    ),
  ], null);
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) =>
      pending.future;
  @override
  Future<CatalogItem?> refreshDetail(
    String id, {
    bool includeActorWorks = true,
  }) => load(id);
}

class PagedSnapshots extends SnapshotForum {
  bool fail = true;
  final preview = Completer<void>();
  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) async {
    if (pageUrl == null) {
      return ForumThreadPage(
        saved.item,
        [saved.floors.first],
        uri: saved.uri,
        next: saved.uri.replace(
          queryParameters: {...saved.uri.queryParameters, 'page': '2'},
        ),
      );
    }
    if (fail) throw const CatalogFailure('网络失败');
    return ForumThreadPage(saved.item, const [
      ForumReply(id: '202', author: '回复者', body: '新内容', floor: 2),
    ], uri: pageUrl);
  }

  @override
  Future<ForumThreadPage?> cachedThread(String id, {Uri? pageUrl}) async =>
      ForumThreadPage(saved.item, const [
        ForumReply(id: '202', author: '回复者', body: '旧内容', floor: 2),
        ForumReply(id: '203', author: '回复者', body: '后来删除', floor: 3),
      ], uri: pageUrl!);
}

class _SearchFeed extends SnapshotFeed {
  ContentPage page(String title) => ContentPage([
    CatalogItem(
      id: 'javbus:movie:DEMO-123',
      kind: ContentKind.movie,
      movieCode: 'DEMO-123',
      title: title,
      subtitle: '',
      body: '',
    ),
  ], null);

  @override
  Future<ContentPage?> cachedFeed(
    FeedQuery query,
    int index, {
    Uri? pageUrl,
  }) async => query.filter == null ? page('旧标题') : null;

  @override
  Future<ContentPage> fetch(FeedQuery query, int index, {Uri? pageUrl}) async =>
      query.filter == null ? await pending.future : const ContentPage([], null);
}

class _DelayedBase extends TestCatalogRepository {
  final pending = Completer<List<CatalogItem>>();
  @override
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  }) => pending.future;
}

void main() {
  late Directory root;
  late DiskCache cache;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('jnext-snapshots-');
    cache = DiskCache(() async => root);
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'decoded history requires the same JSON, identity and session',
    () async {
      final store = MemoryStore();
      final repo = JavbusCatalogRepository(store);
      addTearDown(repo.client.close);
      final decoded = SavedSummaryCache();
      const id = 'javbus:movie:DEMO-001';
      const key = 'catalog-summary/$id';
      final row = {
        'title': '标题',
        'subtitle': '',
        'page': 'https://www.javbus.com/DEMO-001',
      };
      Future<CatalogItem> read() async =>
          (await repo.summaries([id], decoded: decoded)).single;
      store.values[key] = jsonEncode(row);
      final first = await read();
      expect(first.title, '标题');
      expect(await read(), same(first));
      repo.client.accountOwner = 'account-b';
      final next = await read();
      expect(next, isNot(same(first)));
      expect(await read(), same(next));
      store.values[key] = jsonEncode({...row, 'title': '修改'});
      final changed = await read();
      expect(changed.title, '修改');
      decoded.retain((_) => false);
      expect(await read(), isNot(same(changed)));
      for (final bad in [
        'broken',
        jsonEncode({...row, 'page': 'https://www.javbus.com/OTHER-002'}),
      ]) {
        store.values[key] = bad;
        expect((await read()).title, 'DEMO-001');
      }
      store.values.remove(key);
      expect((await read()).title, 'DEMO-001');
    },
  );

  test(
    'supplement history validates changed rows and rechecks access',
    () async {
      final f = await supplement();
      final item = SupplementCatalog.movie(f.site.movie());
      final store = MemoryStore();
      await store.visit(item.id, 'movie', summary: item);
      final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
      addTearDown(repo.dispose);
      final decoded = SavedSummaryCache();
      Future<List<CatalogItem>> read() =>
          repo.summaries([item.id], decoded: decoded);
      final first = (await read()).single;
      expect((await read()).single, same(first));
      final key = 'catalog-summary/${item.id}';
      final saved = store.values[key]!;
      store.values[key] = 'invalid';
      expect(await read(), isEmpty);
      store.values[key] = saved;
      expect((await read()).single.title, first.title);
      await f.session.logout();
      expect(await read(), isEmpty);
    },
  );

  test('Bus ignores a feed read that finishes after account change', () async {
    const query = FeedQuery(ContentKind.movie);
    final repo = JavbusCatalogRepository(MemoryStore(), cache: cache);
    addTearDown(repo.client.close);
    repo.client.accountOwner = 'account-a';
    await cache.writeJson(
      feedCacheKey('account-a', query, 0, null),
      CacheSnapshots.page(const ContentPage([], null)),
    );
    final page = repo.cachedFeed(query, 0);
    repo.client.accountOwner = 'account-b';
    expect(await page, isNull);
  });

  test('supplement cache reads cannot repopulate a new session', () async {
    final f = await supplement();
    final item = SupplementCatalog.movie(f.site.movie());
    final owner = f.session.owner!;
    const query = FeedQuery(ContentKind.movie, movieSource: MovieSource.fc2);
    await cache.writeJson(
      'v1/supplement/$owner/detail/${item.id}',
      CacheSnapshots.item(item),
    );
    await cache.writeJson(
      feedCacheKey(owner, query, 0, null),
      CacheSnapshots.page(ContentPage([item], null)),
    );
    final opened = Completer<void>(), resume = Completer<Directory>();
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
      cache: DiskCache(() {
        opened.complete();
        return resume.future;
      }),
    );
    addTearDown(repo.dispose);
    final detail = repo.load(item.id);
    await opened.future;
    final page = repo.cachedFeed(query, 0);
    await f.session.logout();
    f.site.user = '202';
    await f.session.login(
      username: 'fixture-user',
      password: 'fixture-secret',
      challenge: await f.session.captcha(),
      answer: 'abc',
    );
    expect(f.session.owner, isNot(owner));
    resume.complete(root);
    final rejected = throwsA(isA<CatalogAccessFailure>());
    await Future.wait([
      expectLater(detail, rejected),
      expectLater(page, rejected),
    ]);
    expect(repo.find(item.id), isNull);
  });

  test(
    'supplement summaries keep the session from before the base read',
    () async {
      final f = await supplement();
      final item = SupplementCatalog.movie(f.site.movie());
      final store = MemoryStore(), base = _DelayedBase();
      await store.visit(item.id, 'movie', summary: item);
      final repo = SupplementCatalog(base, f.session, store);
      addTearDown(repo.dispose);
      final result = repo.summaries(['javbus:movie:ABC-123', item.id]);
      await f.session.logout();
      f.site.user = '202';
      await f.session.login(
        username: 'fixture-user',
        password: 'fixture-secret',
        challenge: await f.session.captcha(),
        answer: 'abc',
      );
      base.pending.complete([]);
      expect(await result, isEmpty);
    },
  );

  test(
    'same source and ID refresh the preview without switching sources',
    () async {
      final repo = _SearchFeed();
      final search = MovieSearchController(
        repo,
        'DEMO-123',
        MovieSearchType.all,
        MovieRange.all,
      );
      addTearDown(search.dispose);
      final loaded = search.start();
      await Future<void>.delayed(Duration.zero);
      expect(search.matches.single.display.title, '旧标题');
      repo.pending.complete(repo.page('新标题'));
      await loaded;
      await Future<void>.delayed(Duration.zero);
      final match = search.matches.single;
      expect(match.records.single.title, '新标题');
      expect(match.display.id, match.records.single.id);
      expect(match.display.title, '新标题');
    },
  );
  test(
    'first actress detail also persists its works page with account and range',
    () async {
      var reads = 0;
      final transport = client(
        FixtureAdapter((_) {
          reads++;
          return body(fixture('actress'));
        }),
      );
      addTearDown(transport.close);
      transport.accountOwner = 'account-a';
      final repository = JavbusCatalogRepository(
        MemoryStore(),
        client: transport,
        cache: cache,
        selectedRange: () => MovieRange.magnet,
      );
      final actress = await repository.load('javbus:actress:alpha');
      final query = FeedQuery(
        ContentKind.movie,
        filter: actress!.id,
        movieRange: MovieRange.magnet,
      );
      final reopened = JavbusCatalogRepository(
        MemoryStore(),
        client: transport,
        cache: DiskCache(() async => root),
      );
      final works = await reopened.cachedFeed(query, 0);
      expect(
        works?.items.map((item) => item.id),
        actress.actressInfo!.firstWorks!.items.map((item) => item.id),
      );
      expect(works?.nextUrl, actress.actressInfo!.firstWorks!.nextUrl);
      expect(
        await reopened.cachedFeed(
          FeedQuery(ContentKind.movie, filter: actress.id),
          0,
        ),
        isNull,
      );
      transport.accountOwner = 'account-b';
      expect(await reopened.cachedFeed(query, 0), isNull);
      expect(reads, 1);
    },
  );

  test('catalog detail persists display fields, never write state, and can force refresh', () async {
    var reads = 0;
    final transport = client(
      FixtureAdapter((r) {
        reads++;
        return body(fixture('detail'));
      }),
    );
    addTearDown(transport.close);
    final repository = JavbusCatalogRepository(
      MemoryStore(),
      client: transport,
      cache: cache,
    );
    final first = await repository.load('javbus:movie:DEMO-001');
    expect(first?.movieInfo, isNotNull);
    final reopened = JavbusCatalogRepository(
      MemoryStore(),
      client: transport,
      cache: DiskCache(() async => root),
    );
    final saved = await reopened.load('javbus:movie:DEMO-001');
    expect(reads, 1);
    expect(saved?.title, first?.title);
    expect(saved?.movieInfo?.siteFavorites, isEmpty);
    expect(saved?.movieInfo?.resourcesUri, isNull);
    expect(saved?.movieInfo?.images.length, first?.movieInfo?.images.length);
    await reopened.refreshDetail('javbus:movie:DEMO-001');
    expect(reads, 2);
  });

  test(
    'thread snapshots are partitioned by account and author filter',
    () async {
      final site = ForumFixtureSite();
      addTearDown(site.transport.close);
      site.transport.accountOwner = 'account-a';
      final repo = JavbusForumRepository(site.transport, cache: cache);
      final page = await repo.thread('javbus:post:101');
      final saved = await repo.cachedThread('javbus:post:101');
      expect(
        saved?.floors.first.content.length,
        page.floors.first.content.length,
      );
      expect(saved?.serverTime, isNull);
      final filtered = page.uri.replace(
        queryParameters: {...page.uri.queryParameters, 'authorid': '123'},
      );
      expect(
        await repo.cachedThread('javbus:post:101', pageUrl: filtered),
        isNull,
      );
      site.transport.accountOwner = 'account-b';
      expect(await repo.cachedThread('javbus:post:101'), isNull);
    },
  );

  test(
    'cached thread displays before network; fresh page removes deleted replies',
    () async {
      final repo = SnapshotForum();
      final controller = ForumThreadController(repo, 'javbus:post:101');
      addTearDown(controller.dispose);
      final preview = Completer<void>();
      final operation = controller.restore(
        onPreview: () async {
          preview.complete();
        },
      );
      await preview.future;
      expect(controller.floors.length, 2);
      expect(controller.loading, isTrue);
      repo.pending.complete(
        ForumThreadPage(repo.saved.item, const [
          ForumReply(id: '201', author: '作者', body: '已编辑正文', floor: 1),
        ], uri: repo.saved.uri),
      );
      await operation;
      expect(controller.floors.map((f) => f.id), ['201']);
      expect(controller.floors.first.body, '已编辑正文');
      expect(controller.comments.containsKey('202'), isFalse);
    },
  );

  for (final denied in [false, true]) {
    test('snapshot failure: confirmed denial=$denied', () async {
      final repo = SnapshotForum();
      final controller = ForumThreadController(repo, 'javbus:post:101');
      addTearDown(controller.dispose);
      final preview = Completer<void>();
      final operation = controller.restore(
        onPreview: () async {
          preview.complete();
        },
      );
      await preview.future;
      repo.pending.completeError(
        denied
            ? const CatalogAccessFailure('无权查看')
            : const CatalogFailure('网络失败'),
      );
      await operation;
      expect(controller.item == null, denied);
      expect(controller.error, isA<CatalogFailure>());
    });
  }

  test(
    'feed snapshot is visible while fetching and replaced rather than appended',
    () async {
      final repo = SnapshotFeed();
      final controller = FeedController(
        repo,
        const FeedQuery(ContentKind.movie),
      );
      addTearDown(controller.dispose);
      final shown = Completer<void>();
      controller.addListener(() {
        if (controller.items.isNotEmpty && !shown.isCompleted) shown.complete();
      });
      final load = controller.restore();
      await shown.future;
      expect(controller.items.first.id, 'old');
      repo.pending.complete(const ContentPage([], null));
      await load;
      expect(controller.items, isEmpty);
    },
  );

  test('query keys keep all filter, scope and paging dimensions', () {
    const base = FeedQuery(ContentKind.post, board: ForumBoard.discussion);
    final keys = {
      feedCacheKey('a', base, 0, null),
      feedCacheKey('b', base, 0, null),
      feedCacheKey('a', base, 1, null),
      feedCacheKey(
        'a',
        const FeedQuery(
          ContentKind.post,
          board: ForumBoard.discussion,
          digestOnly: true,
        ),
        0,
        null,
      ),
      feedCacheKey(
        'a',
        const FeedQuery(
          ContentKind.post,
          board: ForumBoard.discussion,
          activity: ForumActivity.week,
        ),
        0,
        null,
      ),
      feedCacheKey(
        'a',
        const FeedQuery(ContentKind.movie, movieRange: MovieRange.magnet),
        0,
        null,
      ),
    };
    expect(keys.length, 6);
  });

  test(
    'failed cached pagination retries against the original page boundary',
    () async {
      final repo = PagedSnapshots();
      final reader = ForumThreadController(repo, 'javbus:post:101');
      addTearDown(reader.dispose);
      await reader.refresh();
      await reader.more();
      expect(reader.floors.map((f) => f.id), ['201', '202', '203']);
      repo.fail = false;
      await reader.retry();
      expect(reader.error, isNull);
      expect(reader.floors.map((f) => f.id), ['201', '202']);
      expect(reader.floors.last.body, '新内容');
    },
  );

  test(
    'saved originals can be reused without tying collection lifetime to cache',
    () async {
      final saved = SavedImagesRepository(
        MemoryStore(),
        () async => Directory('${root.path}/saved'),
      );
      final bytes = Uint8List.fromList([71, 73, 70, 56, 57, 97, 0]);
      final image = await saved.add(
        'a',
        const ImagePostSource(
          id: 'javbus:post:101',
          title: '虚构帖子',
          author: '作者',
        ),
        'https://images.example.test/a.gif',
        bytes,
      );
      expect(await saved.bytesForUrl('a', image.url), bytes);
      expect(await saved.bytesForUrl('b', image.url), isNull);
      final browse = DiskCache(() async => Directory('${root.path}/browse'));
      final key = privateImageKey('a', image.url);
      await browse.load(
        key,
        (_) async => (await saved.bytesForUrl('a', image.url))!,
      );
      await saved.remove('a', image);
      expect(await browse.read(key), bytes);
      expect(await saved.bytesForUrl('a', image.url), isNull);
      final second = await saved.add('a', image.post, image.url, bytes);
      await browse.clear();
      expect(await (await saved.file('a', second)).readAsBytes(), bytes);
    },
  );
}
