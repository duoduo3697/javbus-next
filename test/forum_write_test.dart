import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_write_repository.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/javbus_forum_write_repository.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'auth_test.dart' show MemorySession, userPage;
import 'javbus_test.dart' show FixtureAdapter, client, body, page;
import 'support.dart';

const writeText = '虚构的客户端功能验证内容';
const draftKey = 'javbus:user:123:fixture-reply';
final testPage = Uri.parse(
  'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
);
ForumWriteTarget target(ForumWriteKind kind, {String? replyTo}) =>
    ForumWriteTarget(
      postId: 'javbus:post:101',
      kind: kind,
      page: testPage,
      pid: kind == ForumWriteKind.reply ? null : '201',
      replyTo: replyTo,
    );

String floor(
  int id,
  int number,
  String message, {
  String uid = '123',
  String comments = '',
}) =>
    '''
<div id="post_$id"><div class="avatar"><a href="home.php?mod=space&uid=$uid"><img src="https://images.example.test/avatar.png"></a></div>
<div class="authi"><a class="xw1" href="home.php?mod=space&uid=$uid">虚构作者</a></div><span id="postnum$id">#$number</span>
<table><tr><td class="t_f">$message</td></tr></table><div id="comment_$id">$comments</div></div>''';
String comment(String message, {String uid = '123'}) => '''
<div class="pstl"><div class="psta"><a><img src="https://images.example.test/avatar.png"></a><a href="home.php?mod=space&uid=$uid">虚构点评者</a></div><div class="psti">$message<span class="xg1">2026-01-01 12:00</span></div></div>''';

String formMarkup(
  ForumWriteKind kind, {
  String tid = '101',
  bool captcha = false,
}) {
  final append = kind == ForumWriteKind.append;
  final action = append
      ? 'mod=misc&action=postappend&tid=$tid&pid=201&postappendsubmit=yes'
      : 'mod=post&action=reply&tid=$tid&${kind == ForumWriteKind.comment ? 'pid=201&comment=yes&commentsubmit=yes' : 'fid=37&replysubmit=yes'}';
  final submit = append
      ? 'postappendsubmit'
      : kind == ForumWriteKind.comment
      ? 'commentsubmit'
      : 'replysubmit';
  return '''<form id="${append
      ? 'postappendform'
      : kind == ForumWriteKind.comment
      ? 'commentform'
      : 'postform'}" method="post" action="forum.php?$action">
<input type="hidden" name="formhash" value="fixture-formhash-secret"><input type="hidden" name="posttime" value="12345">
<input type="hidden" name="wysiwyg" value="1"><input type="hidden" name="noticeauthor" value="fixture-notice-token">
<textarea name="${append ? 'postappendmessage' : 'message'}" maxlength="200"></textarea><button name="$submit" value="true">提交</button>
${captcha ? '<script>updateseccode(\'fixtureHash\', 1, \'forum::post\')</script>' : ''}
</form>''';
}

class WriteFixture {
  bool denied = false,
      rejectPost = false,
      lostAck = false,
      storedOnLoss = true,
      moderated = false;
  String? reply, postedComment, appended;
  String commentUid = '123';
  String moderationText = '回复提交成功，等待审核';
  late final adapter = FixtureAdapter(respond);
  late final transport = client(adapter);
  final store = MemoryStore();
  late final auth = AuthRepository(store: MemorySession(), client: transport)
    ..user = const SiteUser(uid: '123', name: '虚构测试用户')
    ..verified = true;
  late final repo = JavbusForumWriteRepository(auth, store);
  WriteFixture() {
    transport.replaceCookies(DefaultCookieJar(), owner: 'javbus:user:123');
  }
  int get posts => adapter.calls.where((r) => r.method == 'POST').length;
  String get thread =>
      '''<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></div><h1 id="thread_subject">虚构主题</h1>
${floor(201, 1, '原始正文${appended == null ? '' : '<p>补充内容：$appended</p>'}', comments: postedComment == null ? '' : comment(postedComment!, uid: commentUid))}
${reply == null ? '' : floor(202, 2, reply!)}''';
  ResponseBody respond(RequestOptions r) {
    final p = r.uri.queryParameters;
    if (r.uri.path == '/forum/' && p.isEmpty) return body(userPage('123'));
    if (r.method == 'POST') {
      if (rejectPost) return body('<div class="alert_error">抱歉，当前权限不能提交</div>');
      final fields = r.data as Map;
      if (!lostAck || storedOnLoss) {
        if (p['action'] == 'postappend') {
          appended = fields['postappendmessage'] as String;
        } else if (p['comment'] == 'yes') {
          postedComment = fields['message'] as String;
        } else {
          reply = fields['message'] as String;
        }
      }
      if (lostAck) {
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        );
      }
      if (moderated) {
        reply = null;
        return body('<div id="messagetext">$moderationText</div>');
      }
      return body('<div id="messagetext">提交成功</div>');
    }
    if (p['mod'] == 'viewthread') return body(thread);
    if (p['action'] == 'commentmore') {
      return body(
        '<root><![CDATA[${postedComment == null ? '暂无点评' : comment(postedComment!, uid: commentUid)}]]></root>',
      );
    }
    if (denied) {
      return body(
        '<root><![CDATA[<div class="alert_error">抱歉，站点没有开启帖子补充功能</div>]]></root>',
      );
    }
    final kind = p['action'] == 'postappend'
        ? ForumWriteKind.append
        : p['action'] == 'comment'
        ? ForumWriteKind.comment
        : ForumWriteKind.reply;
    return body(
      formMarkup(kind).replaceAll('pid=201', 'pid=${p['pid'] ?? '201'}'),
    );
  }

  void close() => auth.dispose();
}

void main() {
  test('a real form cannot overwrite another account or guest draft', () async {
    final f = WriteFixture();
    addTearDown(f.close);
    const other = 'javbus:guest:private-draft';
    await f.store.writeDraft(other, '保留访客草稿');
    final form = await f.repo.prepare(target(ForumWriteKind.reply));
    await expectLater(
      f.repo.submit(form, writeText, draftKey: other),
      throwsA(isA<ForumWriteFailure>()),
    );
    expect(await f.store.readDraft(other), '保留访客草稿');
    expect(f.posts, 0);
  });
  test('custom comment AJAX author is outside avatar and must not become part of the comment text', () {
    final markup =
        '<div class="pstl"><div class="psta"><img src="https://images.example.test/avatar.png"></div><div class="psti"><a class="xi2 xw1" href="home.php?mod=space&uid=123">虚构点评者</a> $writeText <span class="xg1">发表于 <span title="2026-01-01 12:00">刚刚</span></span></div></div>';
    final result = JavbusForumParser.parseComments(
      page(markup).document.body!,
      testPage,
      'javbus:post:101',
      '201',
    );
    expect(result.items.single.author, '虚构点评者');
    expect(result.items.single.authorId, '123');
    expect(result.items.single.body, writeText);
    expect(result.items.single.time, '2026-01-01 12:00');
    expect(
      result.items.single.avatarUrl,
      'https://images.example.test/avatar.png',
    );
  });

  test('missing original avatar uses a verified UCenter layout instead of a commenter avatar', () {
    final first = floor(
      201,
      1,
      '正文',
      uid: '1234',
      comments: comment('点评'),
    ).replaceFirst(RegExp(r'<div class="avatar">[\s\S]*?</div>'), '');
    final second = floor(202, 2, '回复', uid: '5678').replaceFirst(
      'https://images.example.test/avatar.png',
      'https://avatars.example.test/uc/data/avatar/000/00/56/78_avatar_middle.jpg',
    );
    final markup =
        '<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">建议</a></div><h1 id="thread_subject">虚构主题</h1>$first$second';
    final result = JavbusForumParser.thread(
      page(markup, path: '/forum/forum.php?mod=viewthread&tid=101'),
      'javbus:post:101',
    );
    expect(
      result.floors.first.avatarUrl,
      'https://avatars.example.test/uc/data/avatar/000/00/12/34_avatar_middle.jpg',
    );
    expect(
      result.floors.first.comments.single.avatarUrl,
      'https://images.example.test/avatar.png',
    );
    final mismatched = JavbusForumParser.thread(
      page(
        markup.replaceFirst('78_avatar_middle.jpg', '79_avatar_middle.jpg'),
        path: '/forum/forum.php?mod=viewthread&tid=101&page=2',
      ),
      'javbus:post:101',
    );
    expect(mismatched.floors.first.avatarUrl, isNull);
  });
  test('dynamic form validates scope, keeps notification fields in memory and parses captcha requirements', () {
    final t = target(ForumWriteKind.reply);
    final valid = JavbusForumWriteParser.form(
      page(
        formMarkup(t.kind, captcha: true),
        path: '/forum/forum.php?mod=post&action=reply&tid=101&fid=37',
      ),
      t,
      'javbus:user:123',
    );
    expect(valid.fields['wysiwyg'], '0');
    expect(valid.fields['noticeauthor'], 'fixture-notice-token');
    expect(valid.maxLength, 200);
    expect(valid.captchaScript!.queryParameters['modid'], 'forum::post');
    expect(
      () => JavbusForumWriteParser.form(
        page(formMarkup(t.kind, tid: '102')),
        t,
        'javbus:user:123',
      ),
      throwsA(isA<ForumWriteFailure>()),
    );
  });

  for (final kind in ForumWriteKind.values) {
    test(
      'confirmed ${kind.name} reads back the actual target before clearing its draft',
      () async {
        final f = WriteFixture();
        addTearDown(f.close);
        await f.store.writeDraft(
          draftKey,
          jsonEncode(const ForumDraft(body: writeText).toJson()),
        );
        final form = await f.repo.prepare(target(kind));
        final result = await f.repo.submit(form, writeText, draftKey: draftKey);
        expect(f.posts, 1);
        expect(result.pid, kind == ForumWriteKind.reply ? '202' : '201');
        expect(result.moderated, false);
        expect(await f.store.readDraft(draftKey), isNull);
        expect(await f.repo.pending(draftKey), isNull);
        await expectLater(
          f.repo.submit(form, writeText, draftKey: draftKey),
          throwsA(isA<ForumWriteFailure>()),
        );
        expect(f.posts, 1);
      },
    );
  }

  test('permission and disabled append are rejected without a POST; forbidden forms do not become empty data', () async {
    final f = WriteFixture()..denied = true;
    addTearDown(f.close);
    await expectLater(
      f.repo.prepare(target(ForumWriteKind.append)),
      throwsA(
        isA<ForumWriteFailure>().having(
          (e) => e.message,
          'message',
          contains('没有开启'),
        ),
      ),
    );
    expect(f.posts, 0);
  });

  test('a server rejection preserves the draft and requires a fresh single-use form', () async {
    final f = WriteFixture()..rejectPost = true;
    addTearDown(f.close);
    await f.store.writeDraft(draftKey, 'fictional-draft');
    final form = await f.repo.prepare(target(ForumWriteKind.reply));
    await expectLater(
      f.repo.submit(form, writeText, draftKey: draftKey),
      throwsA(
        isA<ForumWriteFailure>().having((e) => e.uncertain, 'uncertain', false),
      ),
    );
    expect(await f.store.readDraft(draftKey), 'fictional-draft');
    expect(await f.repo.pending(draftKey), isNull);
    expect(form.used, true);
    expect(f.posts, 1);
  });

  test('lost response is durable, never automatically replayed and reconciles after repository recreation', () async {
    final f = WriteFixture()..lostAck = true;
    addTearDown(f.close);
    await f.store.writeDraft(draftKey, 'fictional-draft');
    final form = await f.repo.prepare(target(ForumWriteKind.reply));
    await expectLater(
      f.repo.submit(form, writeText, draftKey: draftKey),
      throwsA(
        isA<ForumWriteFailure>().having((e) => e.uncertain, 'uncertain', true),
      ),
    );
    final restored = JavbusForumWriteRepository(f.auth, f.store);
    final pending = (await restored.pending(draftKey))!;
    final raw = jsonEncode(pending.toJson());
    expect(raw, isNot(contains('fixture-formhash-secret')));
    expect(raw, isNot(contains('fixture-notice-token')));
    expect(raw, isNot(contains('seccodeverify')));
    final otherForm = await restored.prepare(target(ForumWriteKind.reply));
    await expectLater(
      restored.submit(otherForm, writeText, draftKey: draftKey),
      throwsA(isA<ForumWriteFailure>()),
    );
    expect(f.posts, 1);
    final result = await restored.reconcile(pending);
    expect(result!.pid, '202');
    expect(f.posts, 1);
    expect(await restored.pending(draftKey), isNull);
  });

  test('unknown result without a matching remote reply stays pending and keeps the draft', () async {
    final f = WriteFixture()
      ..lostAck = true
      ..storedOnLoss = false;
    addTearDown(f.close);
    await f.store.writeDraft(draftKey, 'fictional-draft');
    final form = await f.repo.prepare(target(ForumWriteKind.reply));
    await expectLater(
      f.repo.submit(form, writeText, draftKey: draftKey),
      throwsA(isA<ForumWriteFailure>()),
    );
    final pending = (await f.repo.pending(draftKey))!;
    expect(await f.repo.reconcile(pending), isNull);
    expect(await f.store.readDraft(draftKey), 'fictional-draft');
    expect(f.posts, 1);
    await f.repo.discardPending(pending);
    expect(await f.repo.pending(draftKey), isNull);
    expect(await f.store.readDraft(draftKey), 'fictional-draft');
    expect(f.posts, 1);
  });

  test(
    'a form from an earlier login of the same account cannot submit',
    () async {
      final f = WriteFixture();
      addTearDown(f.close);
      final form = await f.repo.prepare(target(ForumWriteKind.reply));
      f.auth.revision++;
      await expectLater(
        f.repo.submit(form, writeText, draftKey: draftKey),
        throwsA(isA<ForumWriteFailure>()),
      );
      expect(f.posts, 0);
    },
  );

  test('moderated reply reports accepted for review without fabricating a visible floor', () async {
    final f = WriteFixture()..moderated = true;
    addTearDown(f.close);
    final result = await f.repo.submit(
      await f.repo.prepare(target(ForumWriteKind.reply)),
      writeText,
      draftKey: draftKey,
    );
    expect(result.moderated, true);
    expect(result.pid, isNull);
    expect(await f.repo.pending(draftKey), isNull);
  });

  test('native pending-review acknowledgement clears draft without a visible floor', () async {
    final f = WriteFixture()
      ..moderated = true
      ..moderationText = '回復需要審核，請等待通過 如果您的瀏覽器沒有自動跳轉，請點擊此鏈接';
    addTearDown(f.close);
    final result = await f.repo.submit(
      await f.repo.prepare(target(ForumWriteKind.reply)),
      writeText,
      draftKey: draftKey,
    );
    expect(result.moderated, true);
    expect(result.pid, isNull);
    expect(await f.repo.pending(draftKey), isNull);
    expect(f.posts, 1);
  });

  test('review-related rejection is not treated as acceptance', () async {
    final f = WriteFixture()
      ..moderated = true
      ..moderationText = '抱歉，审核未完成不能发表';
    addTearDown(f.close);
    await f.store.writeDraft(draftKey, 'fictional-draft');
    await expectLater(
      f.repo.submit(
        await f.repo.prepare(target(ForumWriteKind.reply)),
        writeText,
        draftKey: draftKey,
      ),
      throwsA(
        isA<ForumWriteFailure>().having((e) => e.uncertain, 'uncertain', false),
      ),
    );
    expect(await f.store.readDraft(draftKey), 'fictional-draft');
    expect(f.posts, 1);
  });

  test(
    'comment to an author keeps one-level association in the submitted text',
    () async {
      final f = WriteFixture();
      addTearDown(f.close);
      final t = target(ForumWriteKind.comment, replyTo: '虚构目标作者');
      await f.repo.submit(
        await f.repo.prepare(t),
        writeText,
        draftKey: draftKey,
      );
      expect(f.postedComment, '回复 虚构目标作者：$writeText');
    },
  );

  test('avatar and signature belong to their actual floor and are absent when unset', () {
    final f = WriteFixture();
    addTearDown(f.close);
    final markup = f.thread;
    final p = page(
      markup.replaceFirst(
        '<div id="comment_201">',
        '<div class="sign"><b>虚构签名</b><img src="https://images.example.test/signature.png"></div><div id="comment_201">',
      ),
      path: '/forum/forum.php?mod=viewthread&tid=101&page=1',
    );
    final thread = JavbusForumParser.thread(p, 'javbus:post:101');
    expect(thread.floors.single.authorId, '123');
    expect(
      thread.floors.single.avatarUrl,
      'https://images.example.test/avatar.png',
    );
    expect(
      thread.floors.single.signature.where((b) => b.image != null),
      hasLength(1),
    );
    expect(thread.floors.single.body, isNot(contains('虚构签名')));
    final unset = JavbusForumParser.thread(
      page(markup, path: '/forum/forum.php?mod=viewthread&tid=101'),
      'javbus:post:101',
    );
    expect(unset.floors.single.signature, isEmpty);
  });
}
