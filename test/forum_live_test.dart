import 'dart:async';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/forum_thread_controller.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'javbus_test.dart' show page, client, body, FixtureAdapter;

String listFixture({
  int fid = 2,
  bool second = false,
  String? filter,
  bool next = true,
}) =>
    '''
<div id="threadlist"><table>
<tbody id="stickthread_900"><tr><td><div class="post_infolist_tit"><a class="s" href="forum.php?mod=viewthread&tid=900">虚构公告</a></div></td></tr></tbody>
<tbody id="normalthread_${second ? 102 : 101}"><tr><td>
<div class="post_infolist_tit">${filter == null ? '' : '<em><a href="forum.php?mod=forumdisplay&fid=$fid&typeid=7">$filter</a></em>'}<a class="s" href="forum.php?mod=viewthread&tid=${second ? 102 : 101}">虚构帖子 ${second ? 2 : 1}</a></div>
<span class="author"><a>虚构作者</a></span><span class="dateline" title="2026-01-01 12:00">刚刚</span><span class="views">12</span><span class="reply">3</span>
<div class="post_infolist_img"><img src="data/attachment/forum/thumbs/fixture.png"><img src="https://images.example.test/second.png"></div>
</td></tr></tbody></table></div>
${next ? '<div class="pg"><a class="nxt" href="forum.php?mod=forumdisplay&fid=$fid&orderby=dateline${filter == null ? '' : '&filter=typeid&typeid=7'}&page=2">下一页</a></div>' : ''}
''';
String commentFixture(int from, int to) => [
  for (var i = from; i <= to; i++)
    '<div id="comment_fixture_$i" class="pstl"><div class="psta"><a>虚构点评者</a></div><div class="psti">虚构点评 $i<span class="xg1">2026-01-01 12:$i</span></div></div>',
].join();
String threadFixture({
  bool second = false,
  bool next = true,
  String signature = '',
}) =>
    '''
<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></div><span id="thread_subject">虚构讨论标题</span>
<div id="post_${second ? 202 : 201}"><div class="authi"><a class="xw1">虚构作者</a></div><em id="authorposton_${second ? 202 : 201}">发表于 <span title="2026-01-01 12:00">刚刚</span></em><a id="postnum${second ? 202 : 201}">#${second ? 16 : 1}</a><table><tr><td id="postmessage_${second ? 202 : 201}" class="t_f">
<p>${second ? '虚构后页回复' : '虚构首楼正文'} <b>重点内容</b></p><div class="quote"><blockquote>引用文本 <a href="https://example.test/quote">原链接</a></blockquote></div><p>图片之前</p><img file="https://images.example.test/original.png" src="loading.gif" width="600" height="400"><p>图片之后 <a href="forum.php?mod=viewthread&tid=102">站内帖子</a><a href="javascript:alert(1)">不执行脚本</a><img smilieid="1" src="static/image/smiley/default/smile.gif" alt="微笑"></p><script>private-script-not-content</script>
</td></tr></table>$signature<div id="comment_${second ? 202 : 201}">${commentFixture(1, 3)}<a onclick="ajaxget('forum.php?mod=misc&action=commentmore&tid=101&pid=${second ? 202 : 201}&page=2','comment');" href="#">更多点评</a></div></div>
${next ? '<div class="pg"><a class="nxt" href="forum.php?mod=viewthread&tid=101&page=2">下一页</a></div>' : ''}
''';
String searchFixture({bool next = true}) =>
    '''
<div id="threadlist"><ul class="slst"><li class="pbw"><h3><a href="forum.php?mod=viewthread&tid=101">虚构搜索结果</a></h3><p class="pbw">虚构摘要</p><p class="xg1"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></p></li></ul></div>
${next ? '<div class="pg"><a class="nxt" href="search.php?mod=forum&searchid=4242&page=2">下一页</a></div>' : ''}
''';

class ForumFixtureSite {
  bool failNext = false, limitSearch = false;
  String signature = '';
  String? threadMarkup, serverDate;
  late final adapter = FixtureAdapter(respond);
  late final transport = client(adapter);
  ResponseBody respond(RequestOptions r) {
    final p = r.uri.queryParameters;
    if (r.uri.path == '/forum/search.php') {
      if (r.method == 'POST') {
        return limitSearch
            ? body('<div id="messagetext">60 秒内只能进行一次搜索</div>')
            : body(
                '',
                status: 302,
                headers: {
                  'location': ['search.php?mod=forum&searchid=4242&page=1'],
                },
              );
      }
      if (p['searchid'] == null) {
        return body(
          '<form id="scform" action="search.php?mod=forum"><input type="hidden" name="formhash" value="fixture-only"><button name="searchsubmit" value="yes">搜索</button></form>',
        );
      }
      return body(searchFixture(next: p['page'] != '2'));
    }
    if (p['mod'] == 'forumdisplay') {
      return failNext && p['page'] == '2'
          ? body('unavailable', status: 503)
          : body(
              listFixture(
                fid: int.parse(p['fid']!),
                second: p['page'] == '2',
                next: p['page'] != '2',
                filter: p['typeid'] == '7' ? '交流' : null,
              ),
            );
    }
    if (p['mod'] == 'viewthread') {
      return failNext && p['page'] == '2'
          ? body('unavailable', status: 503)
          : body(
              threadMarkup ??
                  threadFixture(
                    second: p['page'] == '2',
                    next: p['page'] != '2',
                    signature: signature,
                  ),
              headers: {
                if (serverDate != null) 'date': [serverDate!],
              },
            );
    }
    if (p['action'] == 'commentmore') {
      return failNext
          ? body('unavailable', status: 503)
          : body('<root><![CDATA[${commentFixture(4, 10)}]]></root>');
    }
    return body('missing', status: 404);
  }
}

class DelayedForum implements ForumReadRepository {
  final first = Completer<ForumThreadPage>(),
      second = Completer<ForumThreadPage>();
  int calls = 0;
  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) => (calls++ == 0 ? first : second).future;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test('search preserves emoji and Chinese title text without replacement', () {
    const title = '⛩️虚构中文标题——影片 Example（2026）';
    final result = JavbusForumParser.search(
      page(
        searchFixture(next: false).replaceFirst('虚构搜索结果', title),
        path: '/forum/search.php?mod=forum&searchid=4242',
      ),
      0,
    );
    expect(result.items.single.title, title);
  });
  test('malformed media links do not prevent reading the rest of a thread', () {
    final markup = threadFixture(next: false).replaceFirst(
      '<p>图片之前</p>',
      '<p>图片之前</p><img src="http://data:image/png;base64,fixture">'
          '<a href="https://example.test:invalid/path">无效链接</a>',
    );
    final result = JavbusForumParser.thread(
      page(markup, path: '/forum/forum.php?mod=viewthread&tid=101&page=1'),
      'javbus:post:101',
    );
    expect(result.floors.single.body, contains('虚构首楼正文'));
    expect(result.floors.single.body, contains('图片之后'));
    expect(
      JavbusForumParser.mediaUri(
        Uri.parse('https://www.javbus.com/forum/'),
        'http://data:image/png;base64,fixture',
      ),
      isNull,
    );
  });

  test(
    'list author space keeps a verified UID and rejects external author links',
    () {
      CatalogItem parse(String href) => JavbusForumParser.listing(
        page(
          listFixture().replaceFirst('<a>虚构作者</a>', '<a href="$href">虚构作者</a>'),
          path: '/forum/forum.php?mod=forumdisplay&fid=2&orderby=dateline',
        ),
        const FeedQuery(ContentKind.post, board: ForumBoard.discussion),
        0,
      ).items.first;
      expect(parse('home.php?mod=space&uid=42').authorId, '42');
      expect(
        parse('https://example.test/forum/home.php?mod=space&uid=42').authorId,
        isNull,
      );
    },
  );

  test('custom theme first-post metadata is outside the body and nested date titles are retained', () {
    final markup =
        '<div class="nthread_other"><div class="authi"><a class="au">虚构首楼作者</a><span class="mr10">2026-01-01 12:00</span></div></div>${threadFixture().replaceFirst('id="post_201"', 'id="post_201" class="nthread_firstpostbox"').replaceFirst('<div class="authi"><a class="xw1">虚构作者</a></div>', '').replaceFirst('<em id="authorposton_201">发表于 <span title="2026-01-01 12:00">刚刚</span></em>', '')}';
    final result = JavbusForumParser.thread(
      page(markup, path: '/forum/forum.php?mod=viewthread&tid=101'),
      'javbus:post:101',
    );
    expect(result.floors.first.author, '虚构首楼作者');
    expect(result.floors.first.time, '2026-01-01 12:00');
    final later = JavbusForumParser.thread(
      page(
        threadFixture(second: true, next: false),
        path: '/forum/forum.php?mod=viewthread&tid=101&page=2',
      ),
      'javbus:post:101',
    );
    expect(later.item.subtitle, '网站建议');
    final list = JavbusForumParser.listing(
      page(
        listFixture().replaceFirst(
          '<span class="dateline" title="2026-01-01 12:00">刚刚</span>',
          '<span class="dateline"><span title="2026-01-01 12:00">刚刚</span></span>',
        ),
        path: '/forum/forum.php?mod=forumdisplay&fid=2&orderby=dateline',
      ),
      const FeedQuery(ContentKind.post, board: ForumBoard.discussion),
      0,
    );
    expect(list.items.first.subtitle, contains('2026-01-01 12:00'));
    final oldDate = JavbusForumParser.listing(
      page(
        listFixture()
            .replaceAll('2026-01-01 12:00', '2025-9-8 3:04')
            .replaceFirst(
              '<span class="views">',
              '<div class="post_infolist_other"><span class="time">2025-9-9 4:05</span></div><span class="views">',
            ),
        path: '/forum/forum.php?mod=forumdisplay&fid=2&orderby=dateline',
      ),
      const FeedQuery(ContentKind.post, board: ForumBoard.discussion),
      0,
    );
    expect(oldDate.items.first.subtitle, contains('2025-9-8 3:04'));
  });

  test('real floor date IDs retain nested and older dates without borrowing quoted times', () {
    ForumThreadPage read(String markup) => JavbusForumParser.thread(
      page(markup, path: '/forum/forum.php?mod=viewthread&tid=101&page=2'),
      'javbus:post:101',
    );
    final recent = threadFixture(second: true, next: false)
        .replaceAll('authorposton_202', 'authorposton202')
        .replaceAll('2026-01-01 12:00', '2026-12-2 11:46:41');
    expect(read(recent).floors.single.time, '2026-12-2 11:46:41');
    final old = recent.replaceFirst(
      '发表于 <span title="2026-12-2 11:46:41">刚刚</span>',
      '發表於 2017-9-9 22:38:08',
    );
    expect(read(old).floors.single.time, '發表於 2017-9-9 22:38:08');
    final absent = recent.replaceFirst(
      '<em id="authorposton202">发表于 <span title="2026-12-2 11:46:41">刚刚</span></em>',
      '<blockquote><em id="authorposton999">發表於 2025-1-1 12:00</em></blockquote>',
    );
    expect(read(absent).floors.single.time, isNull);
  });

  test('comment timestamp can be on the time element itself', () {
    final parsed = JavbusForumParser.comments(
      page(
        commentFixture(1, 1).replaceFirst(
          '<span class="xg1">2026-01-01 12:1</span>',
          '<span class="xg1" title="2026-12-2 14:42">5 小時前</span>',
        ),
        path: '/forum/forum.php?mod=misc&action=commentmore&tid=101&pid=201',
      ),
      'javbus:post:101',
      '201',
    );
    expect(parsed.items.single.time, '2026-12-2 14:42');
    expect(parsed.items.single.body, isNot(contains('小時前')));
  });

  test('comment avatar links do not hide the actual author', () {
    final result = JavbusForumParser.comments(
      page(
        commentFixture(1, 1).replaceFirst(
          '<div class="psta">',
          '<div class="psta"><a><img src="avatar.png"></a>',
        ),
        path: '/forum/forum.php?mod=misc&action=commentmore&tid=101&pid=201&page=1',
      ),
      'javbus:post:101',
      '201',
    );
    expect(result.items.single.author, '虚构点评者');
  });

  test('native pager omissions inherit verified context, explicit scope changes still fail', () {
    const q = FeedQuery(
      ContentKind.post,
      board: ForumBoard.discussion,
      filter: '交流',
    );
    final markup = listFixture(
      filter: '交流',
    ).replaceAll('&orderby=dateline&filter=typeid&typeid=7&page=2', '&page=2');
    final result = JavbusForumParser.listing(
      page(
        markup,
        path: '/forum/forum.php?mod=forumdisplay&fid=2&orderby=dateline&filter=typeid&typeid=7',
      ),
      q,
      0,
    );
    expect(result.nextUrl!.queryParameters['orderby'], 'dateline');
    expect(result.nextUrl!.queryParameters['typeid'], '7');
    expect(
      () => JavbusForumParser.listing(
        page(
          markup.replaceFirst('&page=2', '&orderby=lastpost&page=2'),
          path: '/forum/forum.php?mod=forumdisplay&fid=2&orderby=dateline&filter=typeid&typeid=7',
        ),
        q,
        0,
      ),
      throwsA(isA<CatalogFailure>()),
    );
    final thread = JavbusForumParser.thread(
      page(
        threadFixture()
            .replaceFirst(
              'id="post_201"',
              'id="post_201" class="nthread_firstpostbox"',
            )
            .replaceFirst('<a id="postnum201">#1</a>', ''),
        path: '/forum/forum.php?mod=viewthread&tid=101',
      ),
      'javbus:post:101',
    );
    expect(thread.floors.first.floor, 1);
  });

  test('explicit empty search does not require a cached searchid, while expired pagination remains a failure', () {
    final empty = page(
      '<div id="messagetext">对不起，没有找到匹配结果</div>',
      path: '/forum/search.php?mod=forum',
    );
    expect(JavbusForumParser.search(empty, 0).items, isEmpty);
    expect(
      () => JavbusForumParser.search(empty, 1, searchId: '4242'),
      throwsA(isA<CatalogFailure>()),
    );
  });

  test('forum list preserves board, pin partition, category, images and next scope', () {
    final q = FeedQuery(
      ContentKind.post,
      board: ForumBoard.discussion,
      filter: '交流',
    );
    final p = page(
      listFixture(filter: '交流'),
      path: '/forum/forum.php?mod=forumdisplay&fid=2&orderby=dateline&filter=typeid&typeid=7',
    );
    final result = JavbusForumParser.listing(p, q, 0);
    expect(result.items.single.id, 'javbus:post:101');
    expect(result.items.single.category, '交流');
    expect(result.items.single.images, hasLength(2));
    expect(result.nextUrl!.queryParameters['typeid'], '7');
    final pins = JavbusForumParser.listing(
      page(
        listFixture(),
        path: '/forum/forum.php?mod=forumdisplay&fid=2&orderby=dateline',
      ),
      const FeedQuery(
        ContentKind.post,
        board: ForumBoard.discussion,
        pinnedOnly: true,
      ),
      0,
    );
    expect(pins.items.single.id, 'javbus:post:900');
    expect(pins.nextPage, isNull);
    expect(
      () => JavbusForumParser.listing(
        page(
          listFixture(filter: '交流')
              .replaceAll('fid=2&orderby', 'fid=36&orderby'),
          path: p.uri.toString().substring(javbusOrigin.length),
        ),
        q,
        0,
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test(
    'empty, login/permission, deleted and unknown responses remain distinct',
    () {
      final q = const FeedQuery(ContentKind.post, board: ForumBoard.help);
      expect(
        JavbusForumParser.listing(
          page(
            '<div id="threadlist">暂时没有帖子</div>',
            path: '/forum/forum.php?mod=forumdisplay&fid=36&orderby=dateline',
          ),
          q,
          0,
        ).items,
        isEmpty,
      );
      for (final message in ['请先登录后浏览', '阅读权限不足', '指定的主题不存在']) {
        expect(
          () => JavbusForumParser.check(
            page('<div id="messagetext">$message</div>'),
          ),
          throwsA(isA<CatalogFailure>()),
        );
      }
      expect(
        () => JavbusForumParser.listing(
          page(
            '<div>未知响应</div>',
            path: '/forum/forum.php?mod=forumdisplay&fid=36&orderby=dateline',
          ),
          q,
          0,
        ),
        throwsA(isA<CatalogFailure>()),
      );
    },
  );
  test('thread keeps server floors, body order, quotes, links, real images and comments', () {
    final result = JavbusForumParser.thread(
      page(
        threadFixture(),
        path: '/forum/forum.php?mod=viewthread&tid=101&page=1',
      ),
      'javbus:post:101',
    );
    final floor = result.floors.single;
    expect(floor.floor, 1);
    expect(floor.id, '201');
    expect(floor.content.where((b) => b.quoted), isNotEmpty);
    expect(
      floor.content.where((b) => b.image != null).single.image!.url,
      'https://images.example.test/original.png',
    );
    expect(floor.body, contains('图片之后'));
    expect(floor.body, isNot(contains('private-script')));
    expect(floor.comments, hasLength(3));
    expect(floor.commentNext!.queryParameters['pid'], '201');
    expect(result.next!.queryParameters['page'], '2');
    expect(
      JavbusForumParser.thread(
        page(
          threadFixture(second: true, next: false),
          path: '/forum/forum.php?mod=viewthread&tid=101&page=2',
        ),
        'javbus:post:101',
      ).floors.single.floor,
      16,
    );
  });
  test('a concurrent forum submission shares a POST and a new word needs an explicit retry after cooldown', () async {
    final site = ForumFixtureSite();
    addTearDown(site.transport.close);
    var now = DateTime(2026, 1, 1);
    final repo = JavbusForumRepository(site.transport, now: () => now);
    const a = FeedQuery(ContentKind.post, keyword: '网站');
    const b = FeedQuery(ContentKind.post, keyword: '其他');
    int posts() => site.adapter.calls.where((r) => r.method == 'POST').length;
    final first = repo.fetch(a, 0);
    final second = repo.fetch(a, 0);
    final until = now.add(const Duration(minutes: 1));
    final conflict = expectLater(
      repo.fetch(b, 0),
      throwsA(
        isA<ForumSearchLimit>().having((e) => e.retryAt, 'deadline', until),
      ),
    );
    expect(await second, same(await first));
    await conflict;
    expect(posts(), 1);
    final count = site.adapter.calls.length;
    now = until.subtract(const Duration(milliseconds: 1));
    await expectLater(repo.fetch(b, 0), throwsA(isA<ForumSearchLimit>()));
    expect(site.adapter.calls, hasLength(count));
    now = until;
    expect(posts(), 1);
    await repo.fetch(b, 0);
    expect(posts(), 2);
  });
  test(
    'HTTP throttling also blocks attempts before the search form loads',
    () async {
      final adapter = FixtureAdapter((_) => body('limited', status: 429));
      final transport = client(adapter);
      addTearDown(transport.close);
      final repo = JavbusForumRepository(transport);
      for (final term in ['甲', '乙']) {
        await expectLater(
          repo.fetch(FeedQuery(ContentKind.post, keyword: term), 0),
          throwsA(isA<ForumSearchLimit>()),
        );
      }
      expect(adapter.calls, hasLength(1));
    },
  );
  test('search posts server form once, uses actual searchid, covers boards and surfaces throttling', () async {
    final site = ForumFixtureSite();
    addTearDown(site.transport.close);
    final repo = JavbusForumRepository(site.transport);
    final q = const FeedQuery(ContentKind.post, keyword: '网站');
    final result = await repo.fetch(q, 0);
    expect(result.items.single.board, ForumBoard.suggestions);
    expect(result.nextUrl!.queryParameters['searchid'], '4242');
    expect((await repo.fetch(q, 1, pageUrl: result.nextUrl)).nextUrl, isNull);
    final calls = site.adapter.calls.length;
    expect(await repo.fetch(q, 0), same(result));
    await expectLater(
      repo.fetch(const FeedQuery(ContentKind.post, keyword: '另一个词'), 0),
      throwsA(isA<ForumSearchLimit>()),
    );
    expect(site.adapter.calls, hasLength(calls));
    site.limitSearch = true;
    final limited = JavbusForumRepository(site.transport);
    await expectLater(
      limited.fetch(q, 0),
      throwsA(
        isA<CatalogFailure>().having(
          (e) => e.message,
          'message',
          contains('频率'),
        ),
      ),
    );
  });
  test('thread pagination failure retains cursor; retry appends and comments reveal two then five', () async {
    final site = ForumFixtureSite();
    addTearDown(site.transport.close);
    final repo = JavbusForumRepository(site.transport);
    final c = ForumThreadController(repo, 'javbus:post:101');
    addTearDown(c.dispose);
    await c.refresh();
    expect(c.floors, hasLength(1));
    expect(c.comments['201']!.visible, 2);
    site.failNext = true;
    final next = c.next;
    await c.more();
    expect(c.floors, hasLength(1));
    expect(c.next, next);
    expect(c.error, isA<CatalogFailure>());
    await c.moreComments('201');
    expect(c.comments['201']!.visible, 2);
    expect(c.comments['201']!.error, isA<CatalogFailure>());
    site.failNext = false;
    await c.retry();
    expect(c.floors.map((f) => f.floor), [1, 16]);
    expect(c.next, isNull);
    await c.moreComments('201');
    expect(c.comments['201']!.visible, 7);
    expect(c.comments['201']!.items, hasLength(10));
    await c.moreComments('201');
    expect(c.comments['201']!.visible, 10);
    expect(c.comments['201']!.hasMore, isFalse);
  });
  test(
    'refresh drops an older thread response and disposal ignores completion',
    () async {
      final repo = DelayedForum();
      final live = ForumThreadController(repo, 'javbus:post:101');
      addTearDown(live.dispose);
      final first = live.refresh(), second = live.refresh();
      repo.second.complete(
        JavbusForumParser.thread(
          page(
            threadFixture(second: true, next: false),
            path: '/forum/forum.php?mod=viewthread&tid=101&page=2',
          ),
          'javbus:post:101',
        ),
      );
      await second;
      repo.first.complete(
        JavbusForumParser.thread(
          page(
            threadFixture(),
            path: '/forum/forum.php?mod=viewthread&tid=101&page=1',
          ),
          'javbus:post:101',
        ),
      );
      await first;
      expect(live.floors.single.floor, 16);
      final discarded = DelayedForum();
      final closed = ForumThreadController(discarded, 'javbus:post:101');
      final pending = closed.refresh();
      closed.dispose();
      discarded.first.complete(
        JavbusForumParser.thread(
          page(
            threadFixture(),
            path: '/forum/forum.php?mod=viewthread&tid=101&page=1',
          ),
          'javbus:post:101',
        ),
      );
      await pending;
      expect(closed.item, isNull);
    },
  );
  test(
    'forum image redirects never send account cookies to external hosts',
    () async {
      final adapter = FixtureAdapter(
        (r) => r.uri.host == 'www.javbus.com'
            ? body(
                '',
                status: 302,
                headers: {
                  'location': ['https://images.example.test/fixture.png'],
                },
              )
            : ResponseBody.fromBytes(
                Uint8List.fromList([1, 2, 3]),
                200,
                headers: {
                  'content-type': ['image/png'],
                },
              ),
      );
      final transport = client(adapter);
      addTearDown(transport.close);
      await transport.cookies.saveFromResponse(Uri.parse('$javbusOrigin/'), [
        Cookie.fromSetCookieValue('auth=fixture-only; Path=/; Secure'),
      ]);
      expect(
        await transport.media(
          Uri.parse('$javbusOrigin/forum/data/fixture.png'),
          referer: JavbusForumParser.threadUri('javbus:post:101'),
        ),
        [1, 2, 3],
      );
      expect(
        adapter.calls.first.headers['cookie'],
        contains('auth=fixture-only'),
      );
      expect(adapter.calls.last.headers.containsKey('cookie'), isFalse);
    },
  );
}
