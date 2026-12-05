import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/forum_comment_layout.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite;
import 'support.dart';

const spacingMarkup = '''
<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></div>
<span id="thread_subject">虚构间距讨论</span>
<div id="post_201"><div class="authi"><a class="xw1">首楼作者</a></div>
<em id="authorposton_201">发表于 <span title="2026-01-01 12:00">刚刚</span></em>
<a id="postnum201">#1</a><table><tr><td id="postmessage_201" class="t_f"><p>首楼正文保留文章式排版。</p></td></tr></table>
<div id="comment_201"><div id="comment_301" class="pstl"><div class="psta"><a>首楼回复者</a></div><div class="psti">这是首楼下的回复。<span class="xg1">2026-01-01 12:01</span></div></div></div></div>
<div id="post_202"><div class="authi"><a class="xw1">普通评论者</a></div>
<em id="authorposton_202">发表于 <span title="2026-01-01 12:02">刚刚</span></em>
<a id="postnum202">#2</a><table><tr><td id="postmessage_202" class="t_f"><p>普通评论正文从姓名列开始。</p></td></tr></table>
<div id="comment_202"><div id="comment_302" class="pstl"><div class="psta"><a>评论回复者</a></div><div class="psti">这是普通评论下的回复。<span class="xg1">2026-01-01 12:03</span></div></div></div></div>
''';

Finder paragraph(String text) => find.byWidgetPredicate(
  (widget) => widget is RichText && widget.text.toPlainText() == text,
);
Finder author(String name) => find.byWidgetPredicate(
  (widget) => widget is ForumCommentLayout && widget.author == name,
);

void main() {
  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'first-floor reply follows its body column at $size / $scale',
        (tester) async {
          final site = ForumFixtureSite()..threadMarkup = spacingMarkup;
          addTearDown(site.transport.close);
          await mount(tester, site, MemoryStore(), size, scale: scale);
          await tester.tap(find.text('虚构帖子 1'));
          await tester.pumpAndSettle();
          final state = tester.state<RemotePostReaderState>(
            find.byType(RemotePostReader),
          );
          final firstBody = paragraph('首楼正文保留文章式排版。');
          await state.scroll.position.ensureVisible(
            tester.renderObject(firstBody),
          );
          await tester.pumpAndSettle();
          final firstInset =
              tester.getTopLeft(author('首楼回复者')).dx -
              tester.getTopLeft(firstBody).dx;
          final firstGap =
              tester.getTopLeft(author('首楼回复者')).dy -
              tester.getBottomLeft(firstBody).dy;
          final mainAvatarColumn = tester.getTopLeft(author('首楼作者')).dx;
          expect(tester.getTopLeft(firstBody).dx, mainAvatarColumn);
          final body = paragraph('普通评论正文从姓名列开始。');
          await state.scroll.position.ensureVisible(tester.renderObject(body));
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(author('评论回复者')).dx - tester.getTopLeft(body).dx,
            closeTo(firstInset, .1),
          );
          final time = find.text('2026年1月1日 12:02');
          expect(
            tester.getTopLeft(author('评论回复者')).dy -
                tester.getBottomLeft(time).dy,
            closeTo(firstGap, .1),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('post action follows list viewport rather than centered cards', (
    tester,
  ) async {
    final site = ForumFixtureSite()..threadMarkup = spacingMarkup;
    addTearDown(site.transport.close);
    await mount(tester, site, MemoryStore(), const Size(1280, 800));
    expect(tester.getRect(find.byTooltip('发帖')).right, closeTo(1280 - 16, .1));
    await tester.tap(find.text('虚构帖子 1'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byTooltip('发帖')).right,
      lessThan(tester.getRect(find.byType(RemotePostReader)).left),
    );
    expect(tester.getRect(find.byTooltip('写回复')).right, closeTo(1280 - 16, .1));
    expect(tester.takeException(), isNull);
  });
}
