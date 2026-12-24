import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_favorites.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/local_store.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'auth_test.dart' show MemorySession, userPage, containerFor;
import 'javbus_test.dart' show FixtureAdapter, client, body, page;
import 'support.dart';
import 'forum_write_test.dart' show floor;

CatalogItem favoriteItem(int tid) => CatalogItem(
  id: 'javbus:post:$tid',
  kind: ContentKind.post,
  title: '虚构收藏 $tid',
  subtitle: '站内帖子收藏',
  body: '',

  pageUrl: '$javbusOrigin/forum/forum.php?mod=viewthread&tid=$tid',
);
String favoriteRow(int tid) =>
    '''<li id="fav_${10000 + tid}"><a href="home.php?mod=spacecp&ac=favorite&op=delete&favid=${10000 + tid}">删除</a><input type="checkbox" name="favorite[]" value="${10000 + tid}"><a href="forum.php?mod=viewthread&tid=$tid">虚构收藏 $tid</a><span class="xg1">2026-11-20 22:52</span></li>''';
String favoriteList(Iterable<int> ids, {String? next}) =>
    '<ul id="favorite_ul">${ids.map(favoriteRow).join()}</ul>${next == null ? '' : '<div class="pg"><a class="nxt" href="$next">下一页</a></div>'}';
String favoriteForm(int tid, {bool delete = false}) =>
    '''<form method="post" action="home.php?mod=spacecp&ac=favorite&${delete ? 'op=delete&favid=${10000 + tid}&type=all' : 'type=thread&id=$tid&spaceuid=0'}"><input type="hidden" name="formhash" value="fictional-dynamic-token"><input type="hidden" name="${delete ? 'deletesubmit' : 'favoritesubmit'}" value="true"><input type="hidden" name="referer" value="https://outside.example.test/"></form>''';

class ForumFavoriteFixture {
  final ids = <int>{101, 102};
  bool wrongForm = false;
  bool singlePages = false, unknownReadback = false;
  String? threadError;
  bool failSecond = false, reject = false, lostAck = false, malformed = false;
  late final adapter = FixtureAdapter(respond);
  late final transport = client(adapter);
  late final auth = AuthRepository(store: MemorySession(), client: transport)
    ..user = const SiteUser(uid: '42', name: '虚构用户')
    ..verified = true;
  Future<void> initialize() async {
    final jar = DefaultCookieJar();
    await jar.saveFromResponse(Uri.parse('$javbusOrigin/'), [
      Cookie('bus_auth', 'fixture')
        ..path = '/'
        ..secure = true,
    ]);
    auth.client.replaceCookies(jar, owner: 'javbus:user:42');
  }

  Iterable<RequestOptions> get posts =>
      adapter.calls.where((r) => r.method == 'POST');
  int get listReads => adapter.calls
      .where((r) => r.uri.queryParameters['do'] == 'favorite')
      .length;
  ResponseBody respond(RequestOptions r) {
    final p = r.uri.queryParameters;
    if (r.uri.path == '/forum/') return body(userPage('42'));
    if (p['do'] == 'favorite') {
      if (malformed) return body('<div>unknown response</div>');
      final n = int.parse(p['page'] ?? '1');
      if (n == 2 && failSecond) return body('unavailable', status: 503);
      final sorted = ids.toList()..sort();
      if (singlePages) {
        return body(
          favoriteList(
            sorted.skip(n - 1).take(1),
            next: n < sorted.length
                ? 'home.php?mod=space&uid=42&do=favorite&type=all&page=${n + 1}'
                : null,
          ),
        );
      }
      final batch = n == 1 ? sorted.take(1) : sorted.skip(1);
      return body(
        favoriteList(
          batch,
          next: n == 1 && sorted.length > 1
              ? 'home.php?mod=space&uid=42&do=favorite&type=all&page=2'
              : null,
        ).replaceFirst(
          favoriteRow(103),
          favoriteRow(103).replaceFirst(
            '<span class="xg1">2026-11-20 22:52</span>',
            '<span class="xg1">(<span title="2026-12-05 10:30:12">刚刚</span>)</span>',
          ),
        ),
      );
    }
    if (p['mod'] == 'viewthread') {
      if (threadError != null) {
        return body('<div id="messagetext">$threadError</div>', status: 404);
      }
      return body(
        '<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></div><h1 id="thread_subject">虚构收藏 ${p['tid']}</h1>${floor(201, 1, '虚构帖子正文')}',
      );
    }
    if (p['ac'] == 'favorite') {
      final deleting = p['op'] == 'delete';
      final id = deleting
          ? int.parse(p['favid']!) - 10000
          : int.parse(p['id']!);
      if (r.method == 'POST') {
        final fields = r.data as Map;
        expect(fields['formhash'], 'fictional-dynamic-token');
        expect(fields.containsKey('checkall'), false);
        expect(fields.containsKey('favorite[]'), false);
        expect(fields.containsKey('referer'), false);
        if (reject) return body('<div id="messagetext">当前用户组不能修改收藏</div>');
        deleting ? ids.remove(id) : ids.add(id);
        if (lostAck) {
          throw DioException(
            requestOptions: r,
            type: DioExceptionType.connectionError,
          );
        }
        return body(
          '<root><![CDATA[<div id="messagetext">操作成功</div>]]></root>',
        );
      }
      expect(
        p.containsKey('formhash'),
        false,
        reason: 'GET inspection must never contain a submission token',
      );
      if (deleting && !ids.contains(id)) {
        if (unknownReadback) return body('<div>unknown</div>');
        return body('<div id="messagetext">抱歉，您指定的收藏不存在</div>');
      }
      if (!deleting && ids.contains(id)) {
        return body(
          '<root><![CDATA[<div id="messagetext">抱歉，您已收藏，請勿重複收藏</div>]]></root>',
        );
      }
      return body(favoriteForm(wrongForm ? id + 1 : id, delete: deleting));
    }
    return body('unavailable', status: 404);
  }

  void close() => auth.dispose();
}

class CountingSummaryStore extends MemoryStore {
  int summaryReads = 0;
  final requested = <String>{};
  @override
  Future<Map<String, String>> readRecords(Iterable<String> keys) {
    summaryReads++;
    requested.addAll(keys);
    return super.readRecords(keys);
  }
}

void main() {
  const owner = 'javbus:user:42';
  const target = 'javbus:post:102';
  final key = PostFavoriteId.key(owner, target);
  test('full sync persists scoped IDs and a cold cancellation never reads list pages', () async {
    final f = ForumFavoriteFixture();
    await f.initialize();
    addTearDown(f.close);
    final store = MemoryStore();
    final other = PostFavoriteId.key('javbus:user:43', target);
    store.values[other] = 'other';
    final c = await containerFor(f.auth, store);
    await c.read(favoritesProvider.notifier).refresh(kind: ContentKind.post);
    expect(PostFavoriteId.decode(owner, target, store.values[key]), '10102');
    expect(store.values['catalog-summary/$target'], isNot(contains('10102')));
    expect(store.values[key], isNot(contains('formhash')));
    f.failSecond = true;
    await expectLater(
      c.read(favoritesProvider.notifier).refresh(kind: ContentKind.post),
      throwsA(isA<CatalogFailure>()),
    );
    expect(PostFavoriteId.decode(owner, target, store.values[key]), '10102');
    c.dispose();
    final restarted = await containerFor(f.auth, store);
    addTearDown(restarted.dispose);
    final reads = f.listReads;
    await restarted
        .read(favoritesProvider.notifier)
        .toggle(target, item: favoriteItem(102), value: false);
    expect(f.listReads, reads);
    expect(f.posts.single.uri.queryParameters['favid'], '10102');
    expect(f.ids, {101});
    expect(store.values[key], isNull);
    expect(store.values[other], 'other');
    f.failSecond = false;
    f.ids.clear();
    await restarted
        .read(favoritesProvider.notifier)
        .refresh(kind: ContentKind.post);
    expect(await store.records(PostFavoriteId.key(owner, '')), isEmpty);
    expect(store.values[other], 'other');
  });
  test(
    'new favorite confirmed on first page saves ID without syncing other rows',
    () async {
      final f = ForumFavoriteFixture()..lostAck = true;
      await f.initialize();
      addTearDown(f.close);
      final store = MemoryStore();
      final c = await containerFor(f.auth, store);
      addTearDown(c.dispose);
      final item = favoriteItem(99);
      final ctrl = c.read(favoritesProvider.notifier);
      await ctrl.toggle(item.id, item: item, value: true);
      expect(f.listReads, 1);
      expect(await store.favorites(owner: owner), {item.id});
      expect(
        PostFavoriteId.decode(
          owner,
          item.id,
          store.values[PostFavoriteId.key(owner, item.id)],
        ),
        '10099',
      );
      await ctrl.toggle(item.id, item: item, value: false);
      expect(f.listReads, 1);
      expect(f.posts.length, 2);
      expect(f.ids, {101, 102});
    },
  );
  for (final old in [
    'javbus:user:43/$target/10101',
    '$owner/javbus:post:101/10101',
    '$owner/$target/10101&checkall=1',
    '$owner/$target/10200',
  ]) {
    test(
      'stale or malformed mapping falls back to current account without replay $old',
      () async {
        final f = ForumFavoriteFixture();
        await f.initialize();
        addTearDown(f.close);
        final store = MemoryStore()..values[key] = old;
        await ForumFavorites(
          f.auth,
          store: store,
        ).set(favoriteItem(102), false);
        expect(f.listReads, 2);
        expect(f.posts.single.uri.queryParameters['favid'], '10102');
        expect(f.ids, {101});
      },
    );
  }
  test(
    'cached favorite refuses a mismatched fresh form without any write',
    () async {
      final f = ForumFavoriteFixture()..wrongForm = true;
      await f.initialize();
      addTearDown(f.close);
      final store = MemoryStore()
        ..values[key] = PostFavoriteId.encode(owner, target, '10102');
      await expectLater(
        ForumFavorites(f.auth, store: store).set(favoriteItem(102), false),
        throwsA(isA<CatalogFailure>()),
      );
      expect(f.posts, isEmpty);
      expect(f.listReads, 0);
    },
  );

  for (final stale in [false, true]) {
    test(
      'rank only hints a page, live favorite is checked before one POST stale=$stale',
      () async {
        final f = ForumFavoriteFixture()
          ..singlePages = true
          ..lostAck = true;
        f.ids.addAll([103, 104, 105, 106]);
        await f.initialize();
        addTearDown(f.close);
        final store = MemoryStore();
        for (var n = 101; n <= 106; n++) {
          store.values['favorite-time/javbus:user:42/javbus:post:$n'] =
              '2026-09-01 11:${160 - n}';
        }
        if (stale) {
          store.values['favorite-time/javbus:user:42/javbus:post:106'] =
              '2026-09-01 11:57';
        }
        await ForumFavorites(
          f.auth,
          store: store,
        ).set(favoriteItem(106), false);
        expect(f.ids, {101, 102, 103, 104, 105});
        expect(f.posts.single.uri.queryParameters['favid'], '10106');
        if (!stale) expect(f.listReads, 2);
      },
    );
  }
  test(
    'unknown cancellation readback keeps local state and never replays',
    () async {
      final f = ForumFavoriteFixture()..unknownReadback = true;
      await f.initialize();
      addTearDown(f.close);
      final store = MemoryStore();
      final c = await containerFor(f.auth, store);
      addTearDown(c.dispose);
      final item = favoriteItem(101);
      await c.read(favoritesProvider.future);
      await c.read(favoritesProvider.notifier).refresh(kind: ContentKind.post);
      await expectLater(
        c
            .read(favoritesProvider.notifier)
            .toggle(item.id, item: item, value: false),
        throwsA(isA<CatalogFailure>()),
      );
      expect(f.posts.length, 1);
      expect(await store.favorites(owner: 'javbus:user:42'), contains(item.id));
    },
  );

  test('visible favorite summaries update after adding a post and refreshing unchanged IDs', () async {
    final f = ForumFavoriteFixture();
    await f.initialize();
    addTearDown(f.close);
    final store = MemoryStore();
    final c = await containerFor(f.auth, store);
    addTearDown(c.dispose);
    final provider = favoriteItemsProvider((
      'javbus:user:42',
      ContentKind.post,
    ));
    c.listen(provider, (_, _) {});
    expect(await c.read(provider.future), isEmpty);
    final ctrl = c.read(favoritesProvider.notifier);
    await ctrl.toggle('javbus:post:103', item: favoriteItem(103));
    await c.pump();
    expect((await c.read(provider.future)).map((e) => e.item.id), [
      'javbus:post:103',
    ]);
    expect((await c.read(provider.future)).single.recentOrder, 0);
    c.invalidate(provider);
    expect((await c.read(provider.future)).single.recentOrder, 0);
    expect(await store.records('favorite-order/javbus:user:43/'), isEmpty);
    expect(f.posts, hasLength(1));
    f.failSecond = true;
    await expectLater(
      ctrl.refresh(kind: ContentKind.post),
      throwsA(isA<CatalogFailure>()),
    );
    expect((await c.read(provider.future)).single.recentOrder, 0);
    f.failSecond = false;
    await ctrl.refresh(kind: ContentKind.post);
    await c.pump();
    final synced = await c.read(provider.future);
    expect(synced.map((e) => e.item.id), contains('javbus:post:103'));
    expect(
      synced.firstWhere((e) => e.item.id == 'javbus:post:103').collectedAt,
      '2026-12-05 10:30:12',
    );
    expect(synced.every((e) => e.recentOrder == null), isTrue);
  });

  test('large cached collection uses a single local read without network or a 500 item cutoff', () async {
    final store = CountingSummaryStore();
    for (var i = 1; i <= 600; i++) {
      await store.setFavorite(
        'javbus:post:$i',
        true,
        owner: 'javbus:user:42',
        summary: favoriteItem(i),
      );
    }
    final f = ForumFavoriteFixture();
    await f.initialize();
    addTearDown(f.close);
    final repo = JavbusCatalogRepository(store, client: f.transport);
    final items = await repo.summaries(
      await store.favorites(owner: 'javbus:user:42'),
    );
    expect(items.length, 600);
    expect(store.summaryReads, 1);
    expect(f.adapter.calls, isEmpty);
    expect(items.last.title, '虚构收藏 600');
  });
  test('batch summaries reject mismatched cached targets and keep a local fallback', () async {
    final store = CountingSummaryStore();
    store.values['catalog-summary/javbus:post:101'] = jsonEncode({
      'title': '不得显示的错位摘要',
      'subtitle': '',
      'page': 'https://outside.example.test/forum.php?mod=viewthread&tid=101',
    });
    final repo = JavbusCatalogRepository(store);
    final items = await repo.summaries(['javbus:post:101']);
    expect(store.requested, {'catalog-summary/javbus:post:101'});
    expect(items.single.title, '帖子 101');
    expect(store.summaryReads, 1);
    repo.client.close();
  });

  test('queued status observation cannot reverse the collection intent shown at tap time', () async {
    final f = ForumFavoriteFixture();
    await f.initialize();
    addTearDown(f.close);
    final c = await containerFor(f.auth, MemoryStore());
    addTearDown(c.dispose);
    final ctrl = c.read(favoritesProvider.notifier), item = favoriteItem(101);
    final observing = ctrl.observe(item);
    await ctrl.toggle(item.id, item: item, value: true);
    await observing;
    expect(f.posts, isEmpty);
    expect(c.read(favoritesProvider).requireValue, contains(item.id));
  });

  test('single deletion rejects bulk flags and a different favorite category', () {
    for (final extra in [
      '&checkall=1',
      '&favorite[]=10102',
      '&delfavorite=1',
      '&type=forum',
    ]) {
      final uri = Uri.parse(
        '$javbusOrigin/forum/home.php?mod=spacecp&ac=favorite&op=delete&favid=10101$extra',
      );
      expect(ForumFavoritesParser.action(uri, favid: '10101'), false);
    }
  });

  test('list pagination is scoped to current account and keeps tid distinct from favid', () async {
    final f = ForumFavoriteFixture();
    await f.initialize();
    addTearDown(f.close);
    final result = await ForumFavorites(f.auth).fetch();
    expect(result.map((r) => r.item.id), [
      'javbus:post:101',
      'javbus:post:102',
    ]);
    expect(f.listReads, 2);
    expect(f.posts, isEmpty);
    final parsed = ForumFavoritesParser.listing(
      page(
        favoriteList([101]),
        path: '/forum/home.php?mod=space&do=favorite&view=me',
      ),
      '42',
    );
    expect(parsed.items.single.favid, '10101');
  });
  test('collection dates stay scoped to the account and never enter shared summaries', () async {
    final store = MemoryStore();
    const id = 'javbus:post:101';
    CatalogItem dated(String time) => CatalogItem(
      id: id,
      kind: ContentKind.post,
      title: '虚构收藏',
      subtitle: '站内帖子收藏',
      body: '',

      pageUrl: '$javbusOrigin/forum/forum.php?mod=viewthread&tid=101',
      collectedAt: time,
    );
    await store.replaceFavorites(ContentKind.post, [
      dated('2026-11-20 22:52'),
    ], owner: 'javbus:user:42');
    await store.replaceFavorites(ContentKind.post, [
      dated('2026-11-21 10:00'),
    ], owner: 'javbus:user:43');
    expect(
      (await store.records('favorite-time/javbus:user:42/')).values.single,
      '2026-11-20 22:52',
    );
    expect(store.values['catalog-summary/$id'], isNot(contains('2026-11-')));
    await store.setFavorite(id, false, owner: 'javbus:user:42');
    expect(await store.records('favorite-time/javbus:user:42/'), isEmpty);
    expect(
      (await store.records('favorite-time/javbus:user:43/')).values.single,
      '2026-11-21 10:00',
    );
    await store.replaceFavorites(ContentKind.post, [], owner: 'javbus:user:43');
    expect(await store.records('favorite-time/javbus:user:43/'), isEmpty);
  });
  test('favorite date is optional and is not mistaken for publication or an author', () {
    ForumFavoritePage parse(String row) => ForumFavoritesParser.listing(
      page(
        '<ul id="favorite_ul">$row</ul>',
        path: '/forum/home.php?mod=space&do=favorite&view=me',
      ),
      '42',
    );
    expect(
      parse(favoriteRow(101)).items.single.item.collectedAt,
      '2026-11-20 22:52',
    );
    final missing = favoriteRow(101)
        .replaceAll('<span class="xg1">2026-11-20 22:52</span>', '');
    expect(parse(missing).items.single.item.collectedAt, isNull);
    expect(
      parse(favoriteRow(101).replaceAll('2026-11-20 22:52', '未知时间'))
          .items
          .single
          .item
          .collectedAt,
      isNull,
    );
    expect(parse(favoriteRow(101)).items.single.item.authorId, isNull);
    expect(parse(favoriteRow(101)).items.single.item.images, isEmpty);
    expect(
      parse(
        favoriteRow(101).replaceFirst(
          '<span class="xg1">2026-11-20 22:52</span>',
          '<span class="xg1">(<span title="2026-12-05 10:30:12">刚刚</span>)</span>',
        ),
      ).items.single.item.collectedAt,
      '2026-12-05 10:30:12',
    );
  });
  test('unrelated board favorites are not imported into posts', () {
    final html =
        '<ul id="favorite_ul"><li id="fav_900"><a href="forum.php?mod=forumdisplay&fid=36">互助版块</a></li>${favoriteRow(101)}</ul>';
    expect(
      ForumFavoritesParser.listing(
        page(html, path: '/forum/home.php?mod=space&do=favorite&view=me'),
        '42',
      ).items.single.item.id,
      'javbus:post:101',
    );
  });
  test(
    'foreign user, category, gap and malformed rows cannot replace favorites',
    () {
      for (final next in [
        'home.php?mod=space&uid=43&do=favorite&type=all&page=2',
        'home.php?mod=space&uid=42&do=favorite&type=forum&page=2',
        'home.php?mod=space&uid=42&do=favorite&type=all&page=3',
        'https://outside.example.test/?page=2',
      ]) {
        expect(
          () => ForumFavoritesParser.listing(
            page(
              favoriteList([101], next: next),
              path: '/forum/home.php?mod=space&do=favorite&view=me',
            ),
            '42',
          ),
          throwsA(isA<CatalogFailure>()),
        );
      }
      expect(
        () => ForumFavoritesParser.listing(
          page(
            favoriteList([101]).replaceAll('favid=10101', 'favid=10102'),
            path: '/forum/home.php?mod=space&do=favorite&view=me',
          ),
          '42',
        ),
        throwsA(isA<CatalogFailure>()),
      );
    },
  );
  test(
    'status uses only non-mutating GET and never synchronizes the full list',
    () async {
      final f = ForumFavoriteFixture();
      await f.initialize();
      addTearDown(f.close);
      final repo = ForumFavorites(f.auth);
      expect(await repo.status(favoriteItem(101)), true);
      expect(await repo.status(favoriteItem(103)), false);
      expect(f.listReads, 0);
      expect(f.posts, isEmpty);
    },
  );
  test(
    'add and delete are confirmed, idempotent and delete uses the actual favid',
    () async {
      final f = ForumFavoriteFixture();
      await f.initialize();
      addTearDown(f.close);
      final repo = ForumFavorites(f.auth), item = favoriteItem(103);
      await repo.set(item, true);
      await repo.set(item, true);
      expect(f.posts.length, 1);
      expect(f.ids, contains(103));
      await repo.set(item, false);
      await repo.set(item, false);
      expect(f.posts.length, 2);
      expect(f.ids, isNot(contains(103)));
      expect(f.posts.last.uri.queryParameters['favid'], '10103');
    },
  );
  test('lost acknowledgement is reconciled without replaying a POST', () async {
    final f = ForumFavoriteFixture()..lostAck = true;
    await f.initialize();
    addTearDown(f.close);
    final repo = ForumFavorites(f.auth), item = favoriteItem(103);
    await repo.set(item, true);
    expect(f.posts.length, 1);
    await repo.set(item, false);
    expect(f.posts.length, 2);
  });
  test('missing or mismatched dynamic form fails before any write', () {
    for (final html in [
      favoriteForm(103).replaceAll('fictional-dynamic-token', ''),
      favoriteForm(103).replaceAll('id=103', 'id=104'),
      favoriteForm(103)
          .replaceAll('home.php?', 'https://outside.example.test/?'),
    ]) {
      expect(
        () => ForumFavoritesParser.form(
          page(
            html,
            path: '/forum/home.php?mod=spacecp&ac=favorite&type=thread&id=103',
          ),
          tid: '103',
        ),
        throwsA(isA<CatalogFailure>()),
      );
    }
  });
  test('pull sync changes only posts and failed pagination preserves existing cache', () async {
    final f = ForumFavoriteFixture();
    await f.initialize();
    addTearDown(f.close);
    final store = MemoryStore();
    await store.setFavorite('javbus:movie:KEEP', true, owner: 'javbus:user:42');
    await store.setFavorite(
      'javbus:actress:keep',
      true,
      owner: 'javbus:user:42',
    );
    await store.setFavorite(
      'javbus:post:999',
      true,
      owner: 'javbus:user:42',
      summary: favoriteItem(999),
    );
    await store.setFavorite(
      'javbus:post:888',
      true,
      owner: 'javbus:guest',
      summary: favoriteItem(888),
    );
    await store.setFavorite(
      'javbus:post:777',
      true,
      owner: 'javbus:user:43',
      summary: favoriteItem(777),
    );
    final c = await containerFor(f.auth, store);
    addTearDown(c.dispose);
    expect(
      f.listReads,
      0,
      reason: 'login and entering favorites do not synchronize',
    );
    f.failSecond = true;
    await expectLater(
      c.read(favoritesProvider.notifier).refresh(kind: ContentKind.post),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      await store.favorites(owner: 'javbus:user:42'),
      contains('javbus:post:999'),
    );
    f.failSecond = false;
    await c.read(favoritesProvider.notifier).refresh(kind: ContentKind.post);
    expect(await store.favorites(owner: 'javbus:user:42'), {
      'javbus:post:101',
      'javbus:post:102',
      'javbus:movie:KEEP',
      'javbus:actress:keep',
    });
    expect(await store.favorites(owner: 'javbus:guest'), {'javbus:post:888'});
    expect(await store.favorites(owner: 'javbus:user:43'), {'javbus:post:777'});
  });
  test('server rejection and local failure never pretend success or repeat a toggle', () async {
    final f = ForumFavoriteFixture()..reject = true;
    await f.initialize();
    addTearDown(f.close);
    final store = MemoryStore();
    final c = await containerFor(f.auth, store);
    addTearDown(c.dispose);
    final ctrl = c.read(favoritesProvider.notifier), item = favoriteItem(103);
    await expectLater(
      ctrl.toggle(item.id, item: item),
      throwsA(isA<CatalogFailure>()),
    );
    expect(c.read(favoritesProvider).requireValue, isNot(contains(item.id)));
    f.reject = false;
    store.failWrites = true;
    await expectLater(
      ctrl.toggle(item.id, item: item),
      throwsA(isA<StateError>()),
    );
    final count = f.posts.length;
    expect(f.ids, contains(103));
    store.failWrites = false;
    await ctrl.toggle(item.id, item: item);
    expect(f.posts.length, count);
    expect(c.read(favoritesProvider).requireValue, contains(item.id));
  });
  test('known empty collection clears only posts and unknown empty page retains cache', () async {
    final f = ForumFavoriteFixture()..ids.clear();
    await f.initialize();
    addTearDown(f.close);
    final store = MemoryStore();
    await store.setFavorite('javbus:post:999', true, owner: 'javbus:user:42');
    final c = await containerFor(f.auth, store);
    addTearDown(c.dispose);
    f.malformed = true;
    await expectLater(
      c.read(favoritesProvider.notifier).refresh(kind: ContentKind.post),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      await store.favorites(owner: 'javbus:user:42'),
      contains('javbus:post:999'),
    );
    f.malformed = false;
    await c.read(favoritesProvider.notifier).refresh(kind: ContentKind.post);
    expect(await store.favorites(owner: 'javbus:user:42'), isEmpty);
  });
}
