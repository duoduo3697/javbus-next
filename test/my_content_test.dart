import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/profile/my_content_repository.dart';
import 'package:jnext/features/profile/javbus_my_content_repository.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'auth_test.dart' show MemorySession, userPage;
import 'javbus_test.dart' show page, body, client, FixtureAdapter;
import 'forum_live_test.dart' show threadFixture;

String listMarkup(
  MyContentKind kind, {
  bool empty = false,
  String? next,
  int tid = 101,
  String pid = '201',
  bool snippetMismatch = false,
}) {
  final draft = kind == MyContentKind.draft;
  final activity = kind == MyContentKind.reply || kind == MyContentKind.comment;
  final href = draft
      ? 'forum.php?mod=post&action=edit&fid=37&tid=$tid&pid=$pid'
      : activity
      ? 'forum.php?mod=redirect&goto=findpost&ptid=$tid&pid=$pid'
      : 'forum.php?mod=viewthread&tid=$tid';
  return '''<form id="delform" action="home.php?mod=space&do=thread&view=all"><input name="formhash" value="fixture-secret"><table><tr class="th"><th>主题</th><td>最后发表</td></tr>
${empty ? '<tr><td><p class="emp">还没有相关的帖子</p></td></tr>' : '''<tr class="${activity ? 'bw0_all' : ''}"><th><a href="$href">虚构原帖 $tid</a><span class="tps"><a href="forum.php?mod=viewthread&tid=$tid&page=2">2</a></span></th><td><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></td><td class="by"><em>2026-01-01 10:00</em></td></tr>
${activity ? '<tr><td class="xg1">${kind == MyContentKind.reply ? '<a href="forum.php?mod=redirect&goto=findpost&ptid=${snippetMismatch ? 999 : tid}&pid=$pid">虚构回复摘要</a>' : '虚构点评摘要'}</td></tr>' : ''}'''}
</table></form>${next == null ? '' : '<div class="pg"><a class="nxt" href="$next">下一页</a></div>'}''';
}

class MyContentFixture {
  late final adapter = FixtureAdapter(respond);
  late final transport = client(adapter);
  late final auth = AuthRepository(store: MemorySession(), client: transport)
    ..user = const SiteUser(uid: '42', name: '虚构用户')
    ..verified = true;
  bool failSecond = false, expireOnList = false;
  bool emptyLists = false;
  int get listReads => adapter.calls
      .where((c) => c.uri.queryParameters['do'] == 'thread')
      .length;
  Future<void> initialize() async {
    final jar = DefaultCookieJar();
    await jar.saveFromResponse(Uri.parse('$javbusOrigin/'), [
      Cookie('bus_auth', 'fixture')
        ..path = '/'
        ..secure = true,
    ]);
    auth.client.replaceCookies(jar, owner: 'javbus:user:42');
  }

  ResponseBody respond(RequestOptions r) {
    final p = r.uri.queryParameters;
    if (r.uri.path == '/forum/') return body(userPage('42'));
    if (p['do'] == 'thread') {
      if (expireOnList) {
        auth.revision++;
        auth.verified = false;
      }
      final kind = p['filter'] == 'save'
          ? MyContentKind.draft
          : p['type'] == 'reply'
          ? MyContentKind.reply
          : p['type'] == 'postcomment'
          ? MyContentKind.comment
          : MyContentKind.topic;
      final second = p['page'] == '2';
      if (second && failSecond) return body('unavailable', status: 503);
      final next = second
          ? null
          : 'home.php?mod=space&uid=42&view=me&do=thread&type=${JavbusMyContentParser.type(kind)}${kind == MyContentKind.draft ? '&filter=save' : ''}&page=2';
      return body(
        listMarkup(
          kind,
          empty: emptyLists,
          next: next,
          tid: second ? 102 : 101,
          pid: second ? '202' : '201',
        ),
      );
    }
    if (p['mod'] == 'redirect') {
      return body(
        '',
        status: 302,
        headers: {
          'location': [
            'forum.php?mod=viewthread&tid=${p['ptid']}&page=${p['pid'] == '201' ? '1' : '2'}#pid${p['pid']}',
          ],
        },
      );
    }
    if (p['mod'] == 'viewthread') {
      return body(
        threadFixture(
          second: p['page'] == '2',
          next: false,
        ).replaceAll('tid=101', 'tid=${p['tid']}'),
      );
    }
    return body('missing', status: 404);
  }

  void close() => auth.dispose();
}

void main() {
  test('a grouped reply with no valid post id retains its topic without inventing a floor', () {
    final result = JavbusMyContentParser.parse(
      page(
        listMarkup(MyContentKind.reply, pid: '0'),
        path: '/forum/home.php?mod=space&do=thread&view=me&type=reply',
      ),
      MyContentKind.reply,
      '42',
    );
    expect(result.items.single.item.id, 'javbus:post:101');
    expect(result.items.single.pid, isNull);
  });

  test('disabled JavaScript next control is never executed and only verified adjacent links paginate', () {
    final current = page(
      '<div class="pg"><a class="nxt" href="javascript:;">下一页</a></div>',
      path: '/forum/forum.php?mod=viewthread&tid=101',
    );
    expect(
      JavbusForumParser.next(
        current,
        (u) => JavbusForumParser.postId(u) == 'javbus:post:101',
      ),
      isNull,
    );
    final numeric = page(
      '<div class="pg"><a class="nxt" href="javascript:;">下一页</a><a href="forum.php?mod=viewthread&tid=101&page=2">2</a></div>',
      path: '/forum/forum.php?mod=viewthread&tid=101',
    );
    expect(
      JavbusForumParser.next(
        numeric,
        (u) => JavbusForumParser.postId(u) == 'javbus:post:101',
      )?.queryParameters['page'],
      '2',
    );
  });

  test('topics, replies and custom postcomment layout preserve distinct targets and snippets', () {
    for (final kind in [
      MyContentKind.topic,
      MyContentKind.reply,
      MyContentKind.comment,
    ]) {
      final p = page(
        listMarkup(kind),
        path: JavbusMyContentParser.entry(kind)
            .toString()
            .substring(javbusOrigin.length),
      );
      final result = JavbusMyContentParser.parse(p, kind, '42').items.single;
      expect(result.item.id, 'javbus:post:101');
      expect(result.item.title, '虚构原帖 101');
      if (kind == MyContentKind.topic) {
        expect(result.body, isEmpty);
        expect(result.time, '2026-01-01 10:00');
      } else {
        expect(result.pid, '201');
        expect(result.body, kind == MyContentKind.reply ? '虚构回复摘要' : '虚构点评摘要');
        expect(
          result.time,
          isNull,
          reason: 'last poster time is not own reply time',
        );
      }
    }
  });
  test('draft list is independent and does not parse a save listing as published topics', () {
    final result = JavbusMyContentParser.parse(
      page(
        listMarkup(MyContentKind.draft),
        path: '/forum/home.php?mod=space&do=thread&view=me&type=thread&filter=save',
      ),
      MyContentKind.draft,
      '42',
    );
    expect(result.items.single.editUri?.queryParameters['action'], 'edit');
    expect(
      () => JavbusMyContentParser.parse(
        page(
          listMarkup(MyContentKind.draft),
          path: '/forum/home.php?mod=space&do=thread&view=me&type=thread&filter=save',
        ),
        MyContentKind.topic,
        '42',
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('only confirmed empty lists are empty, errors and malformed entries stay failures', () {
    final path = '/forum/home.php?mod=space&do=thread&view=me&type=thread';
    expect(
      JavbusMyContentParser.parse(
        page(listMarkup(MyContentKind.topic, empty: true), path: path),
        MyContentKind.topic,
        '42',
      ).items,
      isEmpty,
    );
    for (final markup in [
      '<form id="delform"><table></table></form>',
      '<div id="messagetext">抱歉，您无权查看</div>',
      '<form id="delform"><table><tr><th><a href="https://outside.example.test/">wrong</a></th></tr></table></form>',
    ]) {
      expect(
        () => JavbusMyContentParser.parse(
          page(markup, path: path),
          MyContentKind.topic,
          '42',
        ),
        throwsA(isA<CatalogFailure>()),
      );
    }
  });
  test(
    'cross-account, category, scope, gap and external next pages are rejected',
    () {
      for (final next in [
        'home.php?mod=space&uid=43&do=thread&view=me&type=reply&page=2',
        'home.php?mod=space&uid=42&do=thread&view=me&type=postcomment&page=2',
        'home.php?mod=space&uid=42&do=thread&view=we&type=reply&page=2',
        'home.php?mod=space&uid=42&do=thread&view=me&type=reply&page=3',
        'https://outside.example.test/?page=2',
      ]) {
        expect(
          () => JavbusMyContentParser.parse(
            page(
              listMarkup(MyContentKind.reply, next: next),
              path: '/forum/home.php?mod=space&do=thread&view=me&type=reply',
            ),
            MyContentKind.reply,
            '42',
          ),
          throwsA(isA<CatalogFailure>()),
        );
      }
    },
  );
  test('a reply snippet cannot silently point to a different thread', () {
    expect(
      () => JavbusMyContentParser.parse(
        page(
          listMarkup(MyContentKind.reply, snippetMismatch: true),
          path: '/forum/home.php?mod=space&do=thread&view=me&type=reply',
        ),
        MyContentKind.reply,
        '42',
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test(
    'repository follows current-account pagination and performs no writes',
    () async {
      final f = MyContentFixture();
      await f.initialize();
      addTearDown(f.close);
      final repo = JavbusMyContentRepository(f.auth);
      final first = await repo.fetch(MyContentKind.comment);
      final next = await repo.fetch(MyContentKind.comment, next: first.next);
      expect(first.items.single.pid, '201');
      expect(next.items.single.pid, '202');
      expect(f.listReads, 2);
      expect(f.adapter.calls.any((r) => r.method == 'POST'), false);
    },
  );
  test('a changed session discards an in-flight personal response', () async {
    final f = MyContentFixture()..expireOnList = true;
    await f.initialize();
    addTearDown(f.close);
    await expectLater(
      JavbusMyContentRepository(f.auth).fetch(MyContentKind.reply),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('floor navigation follows the server redirect to its actual page without reading earlier pages', () async {
    final f = MyContentFixture();
    await f.initialize();
    addTearDown(f.close);
    final repo = JavbusForumRepository(f.transport);
    final result = await repo.thread('javbus:post:101', pid: '202');
    expect(result.floors.any((r) => r.id == '202'), true);
    expect(result.uri.queryParameters['page'], '2');
    expect(f.adapter.calls.length, 2);
    expect(f.adapter.calls.first.uri.queryParameters['pid'], '202');
  });
}
