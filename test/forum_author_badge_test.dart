import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_comment_layout.dart';
import 'package:jnext/features/forum/forum_thread_controller.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite;
import 'javbus_test.dart' show page;
import 'support.dart';

String badgeFloor(
  int id,
  int floor,
  String name,
  String? uid, {
  String content = '<p>虚构评论正文。</p>',
  String comments = '',
}) =>
    '''
<div id="post_$id"><div class="authi"><a class="xw1" ${uid == null ? '' : 'href="home.php?mod=space&uid=$uid"'}>$name</a></div>
<em id="authorposton_$id">发表于 2026-01-01 12:00</em><a id="postnum$id">#$floor</a>
<table><tr><td class="t_f" id="postmessage_$id">$content</td></tr></table>
${comments.isEmpty ? '' : '<div id="comment_$id">$comments</div>'}</div>''';

String badgeComment(int id, String name, String? uid) =>
    '''
<div id="comment_$id" class="pstl"><div class="psta"><a ${uid == null ? '' : 'href="home.php?mod=space&uid=$uid"'}>$name</a></div>
<div class="psti">虚构楼层内回复。<span class="xg1">2026-01-01 12:01</span></div></div>''';

const badgeTopic = '''
<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></div><span id="thread_subject">虚构身份标识讨论</span>
''';
const badgePublisher = '''
<div class="nthread_other"><div class="authi"><a class="au" href="home.php?mod=space&uid=42">林间</a>
<a href="forum.php?mod=viewthread&tid=101&authorid=42">只看该作者</a></div></div>
''';
String get badgeMarkup =>
    '$badgeTopic$badgePublisher'
    '${badgeFloor(201, 1, '林间', '42')}'
    '${badgeFloor(202, 2, '林间', '43', comments: badgeComment(301, '改名后的楼主', '42') + badgeComment(302, '林间', '43') + badgeComment(303, '林间', null))}'
    '${badgeFloor(203, 8, '后续楼主', '42', content: '<div class="quote"><blockquote>林间 发表于 2026-01-01 12:00<br>虚构引用内容。</blockquote></div><p>引用后继续补充。</p>')}';

void main() {
  testWidgets(
    'long nickname and large text keep the badge and body in their own column in both themes',
    (tester) async {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.material(theme),
              home: FTheme(
                data: theme,
                child: Scaffold(
                  body: MediaQuery(
                    data: const MediaQueryData(
                      textScaler: TextScaler.linear(1.6),
                    ),
                    child: const Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: 250,
                        child: ForumCommentLayout(
                          author: '这是一个需要换行展示的很长很长昵称',
                          avatarUrl: null,
                          referer: 'https://www.javbus.com/forum/',
                          isOriginalPoster: true,
                          trailing: Text('#128'),
                          children: [Text('正文仍从昵称左缘开始')],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final name = find.text('这是一个需要换行展示的很长很长昵称');
        final badge = find.text('楼主');
        expect(
          tester.getTopLeft(name).dx,
          tester.getTopLeft(find.text('正文仍从昵称左缘开始')).dx,
        );
        expect(
          tester.getRect(find.text('正文仍从昵称左缘开始')).top -
              tester.getRect(name).bottom,
          closeTo(4, .01),
        );
        expect(tester.getRect(badge).right, lessThanOrEqualTo(250));
        final foreground = tester.widget<Text>(badge).style!.color!;
        final decoration =
            tester
                    .widget<Container>(
                      find
                          .ancestor(of: badge, matching: find.byType(Container))
                          .first,
                    )
                    .decoration!
                as BoxDecoration;
        final a = foreground.computeLuminance(),
            b = decoration.color!.computeLuminance();
        expect(
          (a > b ? a + .05 : b + .05) / (a > b ? b + .05 : a + .05),
          greaterThanOrEqualTo(4.5),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  test('topic UID is available on later pages without the first floor', () {
    final parsed = JavbusForumParser.thread(
      page(
        '$badgeTopic$badgePublisher${badgeFloor(203, 8, '其他人', '43')}',
        path: '/forum/forum.php?mod=viewthread&tid=101&page=2',
      ),
      'javbus:post:101',
    );
    expect(parsed.item.authorId, '42');
    final unknown = JavbusForumParser.thread(
      page(
        '$badgeTopic${badgeFloor(203, 8, '林间', '43')}',
        path: '/forum/forum.php?mod=viewthread&tid=101&page=2',
      ),
      'javbus:post:101',
    );
    expect(unknown.item.authorId, isNull);
  });

  test('topic UID survives a later-page refresh missing topic metadata', () async {
    final site = ForumFixtureSite()..threadMarkup = badgeMarkup;
    addTearDown(site.transport.close);
    final controller = ForumThreadController(
      JavbusForumRepository(site.transport),
      'javbus:post:101',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.authorId, '42');
    site.threadMarkup = '$badgeTopic${badgeFloor(203, 8, '同名的其他人', '43')}';
    await controller.refresh(
      pageUrl: Uri.parse(
        'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=2',
      ),
    );
    expect(controller.authorId, '42');
  });

  for (final size in [const Size(360, 900), const Size(1280, 900)]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'badge identifies the writer by UID across floors, comments and quotes at $size/$scale',
        (tester) async {
          final site = ForumFixtureSite()..threadMarkup = badgeMarkup;
          addTearDown(site.transport.close);
          await mount(tester, site, MemoryStore(), size, scale: scale);
          await tester.tap(find.text('虚构帖子 1'));
          await tester.pumpAndSettle();
          final state = tester.state<RemotePostReaderState>(
            find.byType(RemotePostReader),
          );
          await state.reader.moreComments('202');
          await tester.pumpAndSettle();
          for (final (name, expected) in [('改名后的楼主', true), ('后续楼主', true)]) {
            final row = find.byWidgetPredicate(
              (w) => w is ForumCommentLayout && w.author == name,
            );
            await state.scroll.position.ensureVisible(tester.renderObject(row));
            await tester.pumpAndSettle();
            expect(
              tester.widget<ForumCommentLayout>(row).isOriginalPoster,
              expected,
            );
            expect(
              find.descendant(of: row, matching: find.text('楼主')),
              findsOneWidget,
            );
          }
          await state.scroll.position.ensureVisible(
            tester.renderObject(
              find.byWidgetPredicate(
                (w) => w is ForumCommentLayout && w.author == '后续楼主',
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('引用后继续补充。', findRichText: true), findsOneWidget);
          expect(tester.takeException(), isNull);
          state.scroll.jumpTo(0);
          await tester.pumpAndSettle();
          final rows = tester.widgetList<ForumCommentLayout>(
            find.byType(ForumCommentLayout),
          );
          expect(
            rows.where((r) => r.author == '林间' && !r.isOriginalPoster),
            hasLength(3),
          );
          expect(
            rows.where((r) => r.author == '林间' && r.isOriginalPoster),
            hasLength(1),
          );
        },
      );
    }
  }
}
