import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_messages.dart';
import 'package:jnext/features/profile/site_notices.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/features/library/javbus_client.dart';

import 'auth_test.dart' show userPage;
import 'javbus_test.dart' show page, body, FixtureAdapter;
import 'remaining_protocol_test.dart' show authenticated;

String noticeHeader({bool notice = false, bool pm = false}) =>
    '${userPage('123')}<div id="toptb"><div class="login-detail-wrap"><a href="home.php?mod=space&do=notice">提醒</a><a href="home.php?mod=space&do=pm">私信</a></div></div><ul id="myprompt_menu">${notice ? '<li><a href="home.php?mod=space&do=notice&view=system">系统提醒(2)</a></li>' : ''}${pm ? '<li><a href="home.php?mod=space&do=pm">短消息(1)</a></li>' : ''}</ul>';

JavbusPage noticeRootPage(String html) => page(html, path: '/forum/');

String noticeRow(int id, {bool fresh = false, String? bodyText}) {
  final date = DateTime.utc(2026, 12, 2)
      .add(Duration(minutes: id))
      .toIso8601String()
      .replaceFirst('T', ' ')
      .substring(0, 16);
  return '<dl notice="$id" id="notice_$id"><dd class="m avt mbn"><img src="static/image/systempm.png"></dd><dt><a class="d b" href="home.php?mod=spacecp&ac=common&op=ignore&authorid=0&type=system">屏蔽</a><span class="xg1 xw0">$date</span></dt><dd class="ntc_body" style="${fresh ? 'color:#000;font-weight:bold;' : ''}">${bodyText ?? '虚构系统提醒 $id'}</dd></dl>';
}

String noticeHtml(
  NoticeScope s,
  List<String> rows, {
  String? next,
  String? nav,
}) =>
    '${noticeHeader()}<div id="ct"><div class="mn"><ul class="tb"><li class="a"><a href="${s.uri}">${s.label}</a></li></ul>${rows.isEmpty ? '<div class="emp">目前没有提醒内容</div>' : '<div class="nts">${rows.join()}</div>'}${next == null ? '' : '<div class="pg"><a class="nxt" href="$next">下一页</a></div>'}</div><div class="appl">${nav ?? ''}</div></div>';

class NoticeFixture {
  bool failAll = false;
  int allStatus = 200;
  bool fresh = true,
      pm = false,
      failSystem = false,
      failNext = false,
      rejectAll = false;
  late final adapter = FixtureAdapter(respond);
  ResponseBody respond(RequestOptions r) {
    final q = r.uri.queryParameters;
    if (r.uri.path == '/forum/') {
      return body(noticeHeader(notice: fresh, pm: pm));
    }
    if (failAll && q['do'] == 'notice') return body('unavailable', status: 503);
    if (q['ignore'] != null) {
      if (!rejectAll) fresh = false;
      return body(
        noticeHtml(const NoticeScope('system', '', '系统'), []),
        status: allStatus,
      );
    }
    if (q['do'] == 'pm') {
      return body(
        '${noticeHeader()}<div id="ct"><div class="emp">暂无私信</div></div>',
      );
    }
    final s = SiteNoticeParser.scope(r.uri)!;
    if (s.view == 'system') {
      if (failSystem) return body('unavailable', status: 503);
      final html = noticeHtml(s, [noticeRow(80, fresh: fresh), noticeRow(70)]);
      fresh = false;
      return body(html);
    }
    if (s.view == 'mypost' && s.type == 'post') {
      final second = q['page'] == '2';
      if (second && failNext) return body('unavailable', status: 503);
      return body(
        noticeHtml(
          s,
          [
            for (var i = second ? 40 : 69; i >= (second ? 35 : 40); i--)
              noticeRow(i),
          ],
          next: second
              ? null
              : s.uri
                    .replace(
                      queryParameters: {
                        ...s.uri.queryParameters,
                        'page': '2',
                        'isread': '1',
                      },
                    )
                    .toString(),
        ),
      );
    }
    return body(noticeHtml(s, []));
  }
}

class DelayedNoticeRepo extends SiteNoticeRepository {
  DelayedNoticeRepo(super.account);
  final gate = Completer<SiteNoticePage>();
  @override
  Future<SiteNoticePage> page(NoticeScope scope, {Uri? next}) => gate.future;
}

void main() {
  test('parser keeps arrival snapshot, plain system text, author and exact reply links', () {
    const s = NoticeScope('mypost', 'post', '回复');
    final html =
        noticeHtml(s, [
          noticeRow(
            11,
            fresh: true,
            bodyText: '<a href="home.php?mod=space&uid=456">虚构用户</a>回复了你<br><a href="forum.php?mod=redirect&goto=findpost&ptid=202&pid=303">虚构帖子</a><a href="javascript:alert(1)">危险链接</a><a href="home.php?mod=spacecp&ac=common&op=ignore">忽略</a>',
          ),
        ]).replaceFirst(
          '<dd class="m avt mbn">',
          '<dd class="m avt mbn"><a href="home.php?mod=space&uid=456">头像</a>',
        );
    final result = SiteNoticeParser.parse(
      page(html, path: '${s.uri.path}?${s.uri.query}'),
      s,
      '123',
    );
    final n = result.items.single;
    expect(n.wasUnread, true);
    expect(n.name, '虚构用户');
    expect(n.uid, '456');
    expect(n.body, contains('\n'));
    expect(n.links.map((e) => e.route), [
      '/space/javbus:user:456',
      '/post/javbus:post:202?reply=303',
    ]);
    expect(n.links.any((e) => e.label == '屏蔽'), false);
  });
  test('scope and pagination reject actions, foreign owners, categories and skipped pages', () {
    const s = NoticeScope('mypost', 'post', '回复');
    for (final suffix in [
      '&ignore=all',
      '&uid=456',
      '&formhash=secret',
      '&page=0',
      '&type=post&type=at',
    ]) {
      expect(SiteNoticeParser.scope(Uri.parse('${s.uri}$suffix')), null);
    }
    for (final next in [
      s.uri.replace(
        queryParameters: {...s.uri.queryParameters, 'type': 'at', 'page': '2'},
      ),
      s.uri.replace(queryParameters: {...s.uri.queryParameters, 'page': '3'}),
    ]) {
      expect(
        () => SiteNoticeParser.parse(
          page(
            noticeHtml(s, [noticeRow(11)], next: next.toString()),
            path: '${s.uri.path}?${s.uri.query}',
          ),
          s,
          '123',
        ),
        throwsA(isA<CatalogFailure>()),
      );
    }
    expect(
      () => SiteNoticeParser.parse(
        page(
          noticeHtml(s, [noticeRow(11)]),
          path: '${s.uri.path}?${s.uri.query}',
        ),
        s,
        '789',
      ),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      () => SiteNoticeParser.parse(
        page(
          '${noticeHeader()}<div id="ct"></div>',
          path: '${s.uri.path}?${s.uri.query}',
        ),
        s,
        '123',
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('authenticated zero removes the badge; PM and unrelated body counts remain independent', () {
    expect(SiteMessageParser.unread(noticeRootPage(noticeHeader())), false);
    expect(
      SiteMessageParser.unread(noticeRootPage(noticeHeader(pm: true))),
      true,
    );
    expect(
      SiteMessageParser.unread(
        noticeRootPage(noticeHeader(pm: true)),
        noticesOnly: true,
      ),
      false,
    );
    expect(
      SiteMessageParser.unread(
        noticeRootPage(
          '${noticeHeader()}<article><a href="home.php?mod=space&do=notice">提醒(99)</a></article>',
        ),
      ),
      false,
    );
    expect(
      SiteMessageParser.unread(noticeRootPage('<form id="lsform"></form>')),
      null,
    );
    expect(SiteMessageParser.unread(noticeRootPage(userPage('123'))), null);
  });
  test('merged feed paginates by stable IDs without replaying read-all, and preserves arrival unread until refresh', () async {
    final f = NoticeFixture();
    final current = await authenticated(f.adapter);
    addTearDown(current.dispose);
    final values = <bool>[];
    final feed = SiteNoticeFeed(
      SiteNoticeRepository(SiteAccountRepository(current)),
      current.user!.owner,
      onUnread: values.add,
    );
    addTearDown(feed.dispose);
    await feed.load();
    expect(feed.error, null);
    expect(feed.items.length, 30);
    expect(feed.items.first.id, '80');
    expect(feed.items.where((n) => n.wasUnread).length, 1);
    expect(values.last, false);
    expect(feed.hasMore, true);
    await feed.load();
    expect(feed.items.length, 37);
    expect(feed.items.map((n) => n.id).toSet().length, 37);
    expect(feed.hasMore, false);
    expect(
      f.adapter.calls.any((r) => r.uri.queryParameters.containsKey('ignore')),
      false,
    );
    expect(
      f.adapter.calls.any((r) => r.uri.queryParameters['do'] == 'favorite'),
      false,
    );
    await feed.load(refresh: true);
    expect(feed.items.any((n) => n.wasUnread), false);
  });
  test('partial category failure retains successful rows and retries; failed pagination keeps existing contents', () async {
    final f = NoticeFixture()..failSystem = true;
    final auth = await authenticated(f.adapter);
    addTearDown(auth.dispose);
    final feed = SiteNoticeFeed(
      SiteNoticeRepository(SiteAccountRepository(auth)),
      auth.user!.owner,
    );
    addTearDown(feed.dispose);
    await feed.load();
    expect(feed.items.length, 30);
    expect(feed.error, isNotNull);
    f.failSystem = false;
    f.failNext = true;
    await feed.load();
    expect(feed.items.length, 32);
    expect(feed.items.any((n) => n.id == '80'), true);
    expect(feed.error, isNotNull);
    f.failNext = false;
    await feed.load();
    expect(feed.items.length, 37);
    expect(feed.error, null);
  });
  test('read-all verifies the server, keeps a PM badge and retains snapshots on rejection', () async {
    final f = NoticeFixture()..pm = true;
    final auth = await authenticated(f.adapter);
    addTearDown(auth.dispose);
    final values = <bool>[];
    final feed = SiteNoticeFeed(
      SiteNoticeRepository(SiteAccountRepository(auth)),
      auth.user!.owner,
      onUnread: values.add,
    );
    addTearDown(feed.dispose);
    await feed.load();
    expect(feed.items.first.wasUnread, true);
    f.fresh = true;
    f.rejectAll = true;
    await expectLater(feed.markAll(), throwsA(isA<SiteMutationFailure>()));
    expect(feed.items.first.wasUnread, true);
    f.rejectAll = false;
    await feed.markAll();
    expect(feed.items.any((n) => n.wasUnread), false);
    expect(values.last, true);
  });
  test('a failed all-read response cannot claim success even when the count was already zero', () async {
    final f = NoticeFixture()
      ..fresh = false
      ..allStatus = 503;
    final auth = await authenticated(f.adapter);
    addTearDown(auth.dispose);
    await expectLater(
      SiteMessagesRepository(SiteAccountRepository(auth)).markAllNotices(),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('account switch discards pending notification reads and cannot publish an old badge', () async {
    final auth = await authenticated(NoticeFixture().adapter);
    addTearDown(auth.dispose);
    final repo = DelayedNoticeRepo(SiteAccountRepository(auth)),
        values = <bool>[];
    final feed = SiteNoticeFeed(repo, auth.user!.owner, onUnread: values.add);
    addTearDown(feed.dispose);
    final loading = feed.load();
    await Future<void>.delayed(Duration.zero);
    auth.user = const SiteUser(uid: '789', name: '另一个虚构用户');
    auth.revision++;
    repo.gate.complete(
      const SiteNoticePage(NoticeScope('system', '', '系统'), [], []),
    );
    await loading;
    expect(feed.items, isEmpty);
    expect(values, isEmpty);
    expect(feed.error, contains('账号状态'));
  });
}
