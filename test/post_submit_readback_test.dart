import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/site_post_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/my_content_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'auth_test.dart' show userPage;
import 'javbus_test.dart' show FixtureAdapter, body;
import 'my_content_test.dart' show listMarkup;
import 'remaining_protocol_test.dart' show authenticated, postForm;
import 'support.dart';

String published({String uid = '123'}) =>
    '''<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></div><span id="thread_subject">普通标题</span><div id="post_303"><div class="authi"><a class="xw1" href="home.php?mod=space&uid=$uid">虚构用户</a></div><a id="postnum303">#1</a><table><tr><td class="t_f">普通正文</td></tr></table></div>''';
void main() {
  for (final existing in [true, false]) {
    test(
      existing
          ? 'a redirect to an old topic cannot be reported as a new publication'
          : 'new topic requires same author and content readback',
      () async {
        final adapter = FixtureAdapter((r) {
          final q = r.uri.queryParameters;
          if (r.uri.path == '/forum/') return body(userPage('123'));
          if (q['do'] == 'thread') {
            return body(
              listMarkup(MyContentKind.topic, empty: !existing, tid: 202),
            );
          }
          if (r.method == 'POST') {
            return body(
              '',
              status: 302,
              headers: {
                'location': ['forum.php?mod=viewthread&tid=202'],
              },
            );
          }
          if (q['mod'] == 'viewthread') return body(published());
          return body(postForm);
        });
        final auth = await authenticated(adapter);
        addTearDown(auth.dispose);
        final store = MemoryStore(),
            repo = SitePostRepository(
              SiteAccountRepository(auth),
              MemoryStore(),
            );
        final guarded = SitePostRepository(repo.account, store),
            form = await guarded.prepare(ForumBoard.suggestions);
        if (existing) {
          await expectLater(
            guarded.submit(form, '普通标题', '普通正文', '1'),
            throwsA(isA<SiteMutationFailure>()),
          );
          expect(store.values, isNotEmpty);
        } else {
          expect(
            (await guarded.submit(
              form,
              '普通标题',
              '普通正文',
              '1',
            ))?.queryParameters['tid'],
            '202',
          );
          expect(store.values, isEmpty);
        }
      },
    );
  }
  test('moderation failure is a rejection, not a queued success', () async {
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.path == '/forum/'
            ? userPage('123')
            : r.uri.queryParameters['do'] == 'thread'
            ? listMarkup(MyContentKind.topic, empty: true)
            : r.method == 'POST'
            ? '<div id="messagetext">抱歉，審核失敗</div>'
            : postForm,
      ),
    );
    final auth = await authenticated(adapter);
    addTearDown(auth.dispose);
    final store = MemoryStore(),
        repo = SitePostRepository(SiteAccountRepository(auth), MemoryStore());
    final guarded = SitePostRepository(repo.account, store),
        form = await guarded.prepare(ForumBoard.suggestions);
    await expectLater(
      guarded.submit(form, '普通标题', '普通正文', '1'),
      throwsA(
        isA<CatalogFailure>().having(
          (e) => e.message,
          'message',
          contains('審核失敗'),
        ),
      ),
    );
    expect(store.values, isEmpty);
  });
  test('draft save confirms the newly created draft body, not an old matching title', () async {
    var saved = false;
    final edit = postForm
        .replaceFirst(
          'action=newthread&fid=37&topicsubmit=yes',
          'action=edit&editsubmit=yes',
        )
        .replaceFirst(
          '<input name="subject">',
          '<input type="hidden" name="tid" value="202"><input type="hidden" name="pid" value="303"><input name="subject" value="普通标题">',
        )
        .replaceFirst(
          '<textarea name="message"></textarea>',
          '<textarea name="message">普通正文</textarea>',
        );
    final adapter = FixtureAdapter((r) {
      final q = r.uri.queryParameters;
      if (r.uri.path == '/forum/') return body(userPage('123'));
      if (q['do'] == 'thread') {
        return body(
          listMarkup(
            MyContentKind.draft,
            empty: !saved,
            tid: 202,
            pid: '303',
          ).replaceAll('虚构原帖 202', '普通标题'),
        );
      }
      if (r.method == 'POST') {
        saved = true;
        return body('<div id="messagetext">已保存</div>');
      }
      if (q['action'] == 'edit') return body(edit);
      return body(postForm);
    });
    final auth = await authenticated(adapter);
    addTearDown(auth.dispose);
    final store = MemoryStore(),
        repo = SitePostRepository(SiteAccountRepository(auth), MemoryStore());
    final guarded = SitePostRepository(repo.account, store),
        form = await guarded.prepare(ForumBoard.suggestions);
    await guarded.submit(form, '普通标题', '普通正文', '1', save: true);
    expect(saved, true);
    expect(store.values, isEmpty);
  });
}
