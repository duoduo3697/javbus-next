import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_messages.dart';
import 'package:jnext/features/profile/site_daily_check.dart';
import 'package:jnext/features/profile/javbus_my_content_repository.dart';
import 'package:jnext/features/profile/my_content_repository.dart';
import 'package:jnext/features/forum/site_post_repository.dart';
import 'package:jnext/features/update/app_update.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'auth_test.dart' show MemorySession, userPage;
import 'javbus_test.dart' show page, body, client, FixtureAdapter;
import 'my_content_test.dart' show listMarkup;
import 'support.dart';

const profileForm =
    '''<form method="post" action="home.php?mod=spacecp&ac=profile&op=base"><input type="hidden" name="formhash" value="fixture-token"><input type="hidden" name="profilesubmit" value="true"><table><tr><th>姓名</th><td><input name="realname" value="旧资料" maxlength="10"><select name="gender"><option value="0">保密</option><option value="1" selected>男</option></select></td></tr></table><button name="profilesubmitbtn">保存</button></form>''';
JavbusPage accountPage(String text) =>
    page(text, path: '/forum/home.php?mod=spacecp&ac=profile&op=base');
const pmForm =
    '''<form method="post" action="home.php?mod=spacecp&ac=pm&op=send&touid=456&pmid=0"><input type="hidden" name="formhash" value="fixture-token"><input type="hidden" name="pmsubmit" value="true"><textarea name="message"></textarea></form>''';
const postForm =
    '''<form id="postform" method="post" action="forum.php?mod=post&action=newthread&fid=37&topicsubmit=yes"><input type="hidden" name="formhash" value="fixture-token"><input type="hidden" name="posttime" value="1"><input name="subject"><textarea name="message"></textarea><select name="typeid"><option value="1">意见</option></select><input type="hidden" name="save"><button onclick="document.postsave.value=1">保存草稿</button></form>''';
Future<AuthRepository> authenticated(FixtureAdapter adapter) async {
  final auth = AuthRepository(store: MemorySession(), client: client(adapter))
    ..user = const SiteUser(uid: '123', name: '虚构用户')
    ..verified = true;
  final jar = DefaultCookieJar();
  await jar.saveFromResponse(Uri.parse('$javbusOrigin/'), [
    Cookie('bus_auth', 'fixture')..path = '/',
  ]);
  auth.client.replaceCookies(jar, owner: auth.user!.owner);
  return auth;
}

void main() {
  test('account forms preserve current selections and reject wrong action kinds', () {
    final f = SiteAccountParser.form(
      accountPage(profileForm),
      'profile',
      'javbus:user:123',
      1,
    );
    expect(f.fields.map((e) => e.value), ['旧资料', '1']);
    expect(f.hidden['profilesubmit'], 'true');
    expect(f.hidden.containsKey('profilesubmitbtn'), false);
    expect(
      () => SiteAccountParser.form(
        accountPage(profileForm.replaceFirst('op=base', 'op=password')),
        'profile',
        'javbus:user:123',
        1,
      ),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      SiteAccountParser.formAction(
        Uri.parse(
          '$javbusOrigin/forum/home.php?mod=spacecp&ac=profile&op=base&delete=1',
        ),
        'profile',
      ),
      false,
    );
  });
  test('stale owner form cannot submit and failed validation does not consume form', () async {
    final adapter = FixtureAdapter(
      (r) => body(r.uri.path == '/forum/' ? userPage('123') : profileForm),
    );
    final auth = await authenticated(adapter);
    addTearDown(auth.dispose);
    final repo = SiteAccountRepository(auth),
        f = await SiteAccountRepository(auth).form('profile');
    await expectLater(
      repo.submit(f, {'gender': '999'}),
      throwsA(isA<CatalogFailure>()),
    );
    expect(f.used, false);
    auth.revision++;
    await expectLater(
      repo.submit(f, {'realname': '新资料'}),
      throwsA(isA<CatalogFailure>()),
    );
    expect(adapter.calls.where((c) => c.method == 'POST'), isEmpty);
  });
  test(
    'account success requires matching readback, not just HTTP 200',
    () async {
      final adapter = FixtureAdapter(
        (r) => body(
          r.uri.path == '/forum/'
              ? userPage('123')
              : r.method == 'POST'
              ? '<div id="messagetext">保存成功</div>'
              : profileForm,
        ),
      );
      final auth = await authenticated(adapter);
      addTearDown(auth.dispose);
      final repo = SiteAccountRepository(auth),
          f = await SiteAccountRepository(auth).form('profile');
      await expectLater(
        repo.submit(f, {'realname': '新资料'}),
        throwsA(
          isA<SiteMutationFailure>().having(
            (e) => e.uncertain,
            'uncertain',
            true,
          ),
        ),
      );
      await expectLater(
        repo.submit(f, {'realname': '新资料'}),
        throwsA(isA<CatalogFailure>()),
      );
      expect(adapter.calls.where((c) => c.method == 'POST').length, 1);
    },
  );
  test(
    'profile iframe success callback still requires field readback',
    () async {
      var saved = false;
      final adapter = FixtureAdapter((r) {
        if (r.uri.path == '/forum/') return body(userPage('123'));
        if (r.method == 'POST') {
          saved = true;
          return body("<script>parent.show_success('');</script>");
        }
        return body(
          saved ? profileForm.replaceFirst('旧资料', '新资料') : profileForm,
        );
      });
      final auth = await authenticated(adapter);
      addTearDown(auth.dispose);
      final repo = SiteAccountRepository(auth),
          form = await SiteAccountRepository(auth).form('profile');
      final updated = await repo.submit(form, {'realname': '新资料'});
      expect(
        updated!.fields.singleWhere((f) => f.name == 'realname').value,
        '新资料',
      );
      expect(saved, true);
    },
  );
  test('PM selectors separate sender, body and date without exposing action links', () {
    const text =
        '''<div id="pm_ul"><dl id="pmlist_11"><dd class="avt"><a href="home.php?mod=space&uid=123"><img src="https://image.test/a.jpg"></a></dd><dd class="ptm"><span class="xi2 xw1">你</span><br>普通文字<br><span class="xg1">2026-01-01</span></dd></dl></div>''';
    final parsed = SiteMessageParser.parse(
      page(text, path: '/forum/home.php?mod=space&do=pm&subop=view&touid=456'),
      '123',
      peer: '456',
    );
    expect(parsed.items.single.body, '普通文字');
    expect(parsed.items.single.mine, true);
    expect(parsed.items.single.time, '2026-01-01');
  });
  test('PM prepare rejects recipient mismatch and unsafe conversation routes', () {
    final p = page(pmForm, path: '/forum/home.php?mod=spacecp&ac=pm&touid=456');
    expect(SiteMessageParser.form(p, 'owner', 1, '456').uid, '456');
    expect(
      () => SiteMessageParser.form(p, 'owner', 1, '789'),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      SiteMessageParser.location(
        Uri.parse(
          '$javbusOrigin/forum/home.php?mod=space&do=pm&subop=view&touid=456&ignore=1',
        ),
        peer: '456',
      ),
      false,
    );
  });
  test('PM pagination rejects crossing conversations and identifies explicit empty', () {
    final empty = page(
      '<div class="emp">暂无私信</div>',
      path: '/forum/home.php?mod=space&do=pm&filter=privatepm',
    );
    expect(SiteMessageParser.parse(empty, '123').items, isEmpty);
    final wrong = page(
      '<div class="emp">暂无私信</div><div class="pg"><a class="nxt" href="home.php?mod=space&do=pm&subop=view&touid=789&page=2">下一页</a></div>',
      path: '/forum/home.php?mod=space&do=pm&subop=view&touid=456',
    );
    expect(
      () => SiteMessageParser.parse(wrong, '123', peer: '456'),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('all-read is an explicit write and succeeds only after safe unread verification', () async {
    var read = false;
    final adapter = FixtureAdapter((r) {
      if (r.uri.queryParameters['ignore'] == '1') {
        read = true;
        return body('<div class="emp">暂无提醒</div>');
      }
      if (r.uri.path == '/forum/') {
        return body(
          '${userPage('123')}<div id="toptb"><div class="login-detail-wrap"><a href="home.php?mod=space&do=notice">提醒(${read ? 0 : 2})</a><a href="home.php?mod=space&do=pm">私信(0)</a></div></div>',
        );
      }
      return body('<div class="emp">暂无私信</div>');
    });
    final auth = await authenticated(adapter);
    addTearDown(auth.dispose);
    final repo = SiteMessagesRepository(SiteAccountRepository(auth));
    await repo.list();
    expect(
      adapter.calls.where((r) => r.uri.queryParameters['do'] == 'notice'),
      isEmpty,
    );
    expect(await repo.markAllNotices(), false);
    expect(read, true);
    expect(
      adapter.calls.where((r) => r.uri.queryParameters['ignore'] == '1').length,
      1,
    );
  });
  test('unconfirmed all-read does not report server success', () async {
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.path == '/forum/'
            ? '${userPage('123')}<div id="toptb"><div class="login-detail-wrap"><a href="home.php?mod=space&do=notice">提醒(2)</a></div></div>'
            : '<div class="emp">暂无提醒</div>',
      ),
    );
    final auth = await authenticated(adapter);
    addTearDown(auth.dispose);
    await expectLater(
      SiteMessagesRepository(SiteAccountRepository(auth)).markAllNotices(),
      throwsA(isA<SiteMutationFailure>()),
    );
  });
  test('notification counters ignore user names and PM form rejects other recipients', () {
    expect(
      SiteMessageParser.unread(
        page('<a href="home.php?mod=space&do=pm">用户123</a>'),
      ),
      null,
    );
    final unsafe = pmForm.replaceFirst('pmid=0', 'pmid=0&plid=999');
    expect(
      () => SiteMessageParser.form(
        page(unsafe, path: '/forum/home.php?mod=spacecp&ac=pm&touid=456'),
        'owner',
        1,
        '456',
      ),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      JavbusMyContentParser.matches(
        Uri.parse(
          '$javbusOrigin/forum/home.php?mod=space&do=thread&view=me&type=reply&ignore=1',
        ),
        MyContentKind.reply,
        '123',
      ),
      false,
    );
  });
  test(
    'public space retains reply floor targets and cannot request others drafts',
    () {
      final p = page(
        listMarkup(MyContentKind.reply),
        path: '/forum/home.php?mod=space&uid=456&do=thread&view=me&type=reply',
      );
      final parsed = JavbusMyContentParser.parse(
        p,
        MyContentKind.reply,
        '456',
        publicSpace: true,
      );
      expect(parsed.items.single.pid, '201');
      expect(
        JavbusMyContentParser.spaceMatches(
          JavbusMyContentParser.entry(MyContentKind.draft),
          MyContentKind.draft,
          '456',
        ),
        false,
      );
    },
  );
  test('public replies accept native pagination order while retaining owner and kind', () {
    const next =
        '/forum/home.php?mod=space&uid=456&do=thread&view=me&type=reply&order=dateline&page=2';
    final parsed = JavbusMyContentParser.parse(
      page(
        '${listMarkup(MyContentKind.reply)}<div class="pg"><a class="nxt" href="$next">下一页</a></div>',
        path: '/forum/home.php?mod=space&uid=456&do=thread&view=me&type=reply',
      ),
      MyContentKind.reply,
      '456',
      publicSpace: true,
    );
    expect(parsed.next?.queryParameters['order'], 'dateline');
    for (final changed in [
      next.replaceFirst('uid=456', 'uid=789'),
      next.replaceFirst('type=reply', 'type=thread'),
      next.replaceFirst('order=dateline', 'order=unknown'),
    ]) {
      expect(
        JavbusMyContentParser.spaceMatches(
          Uri.parse('https://www.javbus.com$changed'),
          MyContentKind.reply,
          '456',
        ),
        false,
      );
    }
  });
  test(
    'daily check uses server clock and displayed timezone across midnight',
    () {
      final p = JavbusPage(
        Uri.parse(javbusOrigin),
        200,
        html.parse('<footer>GMT+8</footer>'),
        serverTime: DateTime.utc(2026, 12, 1, 16, 0),
      );
      expect(siteDate(p), '2026-12-02');
      expect(siteDate(page('<footer>GMT+8</footer>')), null);
      expect(
        siteDate(
          JavbusPage(
            Uri.parse(javbusOrigin),
            200,
            html.parse('<article>GMT+8</article>'),
            serverTime: DateTime.utc(2026, 12, 1, 16),
          ),
        ),
        null,
      );
      expect(
        SiteDailyParser.earned(
          const SiteTable([], [
            ['每天登录', '2', '1', '1', '1', '2026-12-02 00:01'],
          ]),
          '2026-12-02',
        ),
        true,
      );
      expect(
        SiteDailyParser.earned(
          const SiteTable([], [
            ['每天登录', '2', '0', '1', '1', '2026-12-01 00:01'],
          ]),
          '2026-12-02',
        ),
        false,
      );
    },
  );
  test('posting uses actual categories and a closed permission never yields a form', () {
    final p = page(
      postForm,
      path: '/forum/forum.php?mod=post&action=newthread&fid=37',
    );
    final f = SitePostParser.parse(p, 'owner', 1, ForumBoard.suggestions);
    expect(f.categories, {'1': '意见'});
    expect(f.canSave, true);
    expect(
      () => SitePostParser.parse(p, 'owner', 1, ForumBoard.discussion),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      () => SitePostParser.parse(
        page('<div id="messagetext">抱歉，没有发帖权限</div>'),
        'owner',
        1,
        ForumBoard.discussion,
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  for (final moved in [false, true]) {
    test(
      'draft uses its list page only as an ownership lookup hint moved=$moved',
      () async {
        final adapter = FixtureAdapter((r) {
          final q = r.uri.queryParameters;
          if (q['action'] == 'edit') {
            return body(
              postForm.replaceFirst(
                'action=newthread',
                'action=edit&tid=101&pid=201',
              ),
            );
          }
          if (r.uri.path == '/forum/') return body(userPage('123'));
          return body(
            listMarkup(
              MyContentKind.draft,
              tid: moved && q['page'] == '9' ? 102 : 101,
            ),
          );
        });
        final auth = await authenticated(adapter);
        addTearDown(auth.dispose);
        final repo = SitePostRepository(
          SiteAccountRepository(auth),
          MemoryStore(),
        );
        final f = await repo.restore('101', pageHint: 9);
        expect(f.draftId, '101');
        expect(f.draftPage, moved ? null : 9);
        expect(
          adapter.calls
              .where((r) => r.uri.queryParameters['filter'] == 'save')
              .map((r) => r.uri.queryParameters['page'] ?? '1'),
          moved ? ['9', '1'] : ['9'],
        );
        expect(adapter.calls.where((r) => r.method == 'POST'), isEmpty);
      },
    );
  }
  test(
    'saved draft can stay on page nine; reuse the verified entry exactly once',
    () async {
      final adapter = FixtureAdapter((r) {
        final q = r.uri.queryParameters;
        if (r.method == 'POST') return body('<div id="messagetext">已保存</div>');
        if (q['action'] == 'edit') {
          return body(
            postForm
                .replaceFirst('action=newthread', 'action=edit&tid=101&pid=201')
                .replaceFirst('name="subject"', 'name="subject" value="示例"')
                .replaceFirst(
                  'name="message"></textarea>',
                  'name="message">正文</textarea>',
                ),
          );
        }
        return body(
          listMarkup(MyContentKind.draft, tid: q['page'] == '9' ? 101 : 102),
        );
      });
      final auth = await authenticated(adapter);
      addTearDown(auth.dispose);
      final repo = SitePostRepository(
        SiteAccountRepository(auth),
        MemoryStore(),
      );
      final f = await repo.restore('101', pageHint: 9);
      final before = adapter.calls.length;
      await repo.submit(f, '示例', '正文', '1', save: true);
      final reads = adapter.calls.skip(before);
      expect(reads.where((r) => r.method == 'POST'), hasLength(1));
      expect(
        reads
            .where((r) => r.uri.queryParameters['filter'] == 'save')
            .map((r) => r.uri.queryParameters['page']),
        ['9', '9'],
      );
      expect(
        reads.where(
          (r) => r.method == 'GET' && r.uri.queryParameters['action'] == 'edit',
        ),
        hasLength(1),
      );
    },
  );

  test('draft edit is possible only after finding the draft in current owners real list', () async {
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.path == '/forum/'
            ? userPage('123')
            : listMarkup(MyContentKind.draft, empty: true),
      ),
    );
    final auth = await authenticated(adapter);
    addTearDown(auth.dispose);
    final repo = SitePostRepository(SiteAccountRepository(auth), MemoryStore());
    await expectLater(repo.restore('101'), throwsA(isA<CatalogFailure>()));
    expect(
      adapter.calls.where((e) => e.uri.queryParameters['action'] == 'edit'),
      isEmpty,
    );
  });
  test(
    'unknown post outcome persists a replay guard with no dynamic tokens',
    () async {
      final adapter = FixtureAdapter(
        (r) => body(
          r.uri.path == '/forum/'
              ? userPage('123')
              : r.uri.queryParameters['do'] == 'thread'
              ? listMarkup(MyContentKind.topic, empty: true)
              : r.method == 'POST'
              ? '<html>unknown</html>'
              : postForm,
        ),
      );
      final auth = await authenticated(adapter);
      addTearDown(auth.dispose);
      final store = MemoryStore(),
          repo = SitePostRepository(SiteAccountRepository(auth), MemoryStore());
      final guarded = SitePostRepository(repo.account, store),
          f = await guarded.prepare(ForumBoard.suggestions);
      await expectLater(
        guarded.submit(f, '普通标题', '普通正文', '1'),
        throwsA(isA<SiteMutationFailure>()),
      );
      expect(jsonEncode(store.values), isNot(contains('fixture-token')));
      final fresh = await guarded.prepare(ForumBoard.suggestions);
      await expectLater(
        guarded.submit(fresh, '普通标题', '普通正文', '1'),
        throwsA(isA<SiteMutationFailure>()),
      );
      expect(adapter.calls.where((r) => r.method == 'POST').length, 1);
    },
  );
  test('release parser accepts only project release APK and rejects invalid digest', () {
    Map<String, dynamic> release(String url, {String? digest}) => {
      'name': '0.2.0',
      'assets': [
        {
          'name': 'jnext-arm64.apk',
          'browser_download_url': url,
          'size': 1234,
          'digest': ?digest,
        },
      ],
    };
    expect(
      ReleaseParser.parse(
        release(
          'https://github.com/duoduo3697/javbus-next/releases/download/v0.2/jnext.apk',
        ),
      ).size,
      1234,
    );
    expect(
      () => ReleaseParser.parse(release('https://evil.test/file.apk')),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      ReleaseParser.assetUri(
        Uri.parse(
          'https://github.com/duoduo3697/jnext-downloads/releases/download/v1/jnext-arm64.apk',
        ),
      ),
      false,
    );
    expect(
      () => ReleaseParser.parse(
        release(
          'https://github.com/duoduo3697/javbus-next/releases/download/v0.2/jnext.apk',
          digest: 'md5:xxx',
        ),
      ),
      throwsA(isA<CatalogFailure>()),
    );
    final variants = release(
      'https://github.com/duoduo3697/javbus-next/releases/download/v0.2/jnext-arm64.apk',
    );
    (variants['assets'] as List).insert(0, {
      'name': 'jnext-x86_64.apk',
      'size': 10,
      'browser_download_url': 'https://github.com/duoduo3697/javbus-next/releases/download/v0.2/jnext-x86_64.apk',
    });
    expect(ReleaseParser.parse(variants).url.path, endsWith('jnext-arm64.apk'));
    expect(ReleaseParser.compareVersion('v0.2.0', '0.1.0+1'), 1);
    expect(ReleaseParser.compareVersion('v0.1.0', '0.1.0+1'), 0);
    expect(
      ReleaseParser.assetUri(
        Uri.parse('http://github.com/file'),
        redirect: true,
      ),
      false,
    );
  });
}

String? siteDate(JavbusPage p) =>
    SiteDailyParser.day(p.serverTime, SiteAccountParser.timeOffset(p));
