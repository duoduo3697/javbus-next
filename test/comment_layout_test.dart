import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/forum_comment_layout.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/profile/profile_widgets.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'support.dart';

String commentLayoutThread() => '''${threadFixture(next: false)}
<div id="post_202"><div class="authi"><a class="xw1" href="home.php?mod=space&amp;uid=555">虚构长名字回复作者</a></div>
<em id="authorposton202">2026-01-01 12:02</em><span id="postnum202">#2</span>
<div class="t_f"><div class="quote"><blockquote><p>引用首楼来源</p><p>完整的旧楼原文</p></blockquote></div><p> \n &nbsp; <b>本次</b>新回复正文 &nbsp; </p><p>第二段仍然紧凑</p></div>
<div id="comment_202"><div id="nested-layout" class="pstl"><div class="psta"><a>楼层内作者</a></div><div class="psti"> \n &nbsp; 楼层内回复正文 &nbsp; <span class="xg1">2026-01-01 12:03</span></div></div></div></div>
''';

void main() {
  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'B floor, quote, child reply and footer share text columns at $size with large text',
      (tester) async {
        final site = ForumFixtureSite()..threadMarkup = commentLayoutThread();
        addTearDown(site.transport.close);
        await mount(tester, site, MemoryStore(), size, scale: 1.6);
        await tester.tap(find.byType(PostTile).first);
        await tester.pumpAndSettle();
        final state = tester.state<RemotePostReaderState>(
          find.byType(RemotePostReader),
        );
        await tester.scrollUntilVisible(
          find.text('本次新回复正文'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        final name = find.text('虚构长名字回复作者');
        final body = find.text('本次新回复正文');
        final quote = find.byKey(const ValueKey('quote-202-0'));
        final textLeft = tester.getTopLeft(name).dx;
        final authorLayout = find.ancestor(
          of: name,
          matching: find.byType(ForumCommentLayout),
        );
        final avatar = find.descendant(
          of: authorLayout.first,
          matching: find.byType(PersonAvatar),
        );
        expect(tester.getTopLeft(avatar.first).dy, tester.getTopLeft(name).dy);
        expect(tester.getTopLeft(body).dx, textLeft);
        expect(tester.getTopLeft(quote).dx, textLeft);
        await tester.tapAt(
          tester.getTopLeft(find.text('引用首楼来源')) + const Offset(6, 6),
        );
        await tester.pumpAndSettle();
        expect(find.text('回复评论'), findsNothing);
        // Old block-zero anchors survive grouping the first quote with its author.
        expect(state.keys['202:0']?.currentContext, isNotNull);
        await tester.scrollUntilVisible(
          find.text('楼层内回复正文'),
          160,
          scrollable: find.byType(Scrollable).last,
        );
        final nested = find.byKey(const ValueKey('comment-nested-layout'));
        final childName = find.text('楼层内作者');
        final childBody = find.text('楼层内回复正文');
        final childTime = find.text('2026年1月1日 12:03');
        final childAvatar = find.descendant(
          of: nested,
          matching: find.byType(PersonAvatar),
        );
        expect(
          tester.getTopLeft(childAvatar).dy,
          tester.getTopLeft(childName).dy,
        );
        expect(
          tester.getTopLeft(childBody).dx,
          tester.getTopLeft(childName).dx,
        );
        expect(
          tester.getTopLeft(childTime).dx,
          tester.getTopLeft(childName).dx,
        );
        expect(
          tester.getTopLeft(childTime).dy,
          greaterThan(tester.getTopLeft(childBody).dy),
        );
        expect(
          tester.getTopLeft(childName).dx - textLeft,
          ForumCommentLayout.contentInset,
        );
        expect(
          tester
              .widget<ForumAvatar>(
                find.descendant(of: nested, matching: find.byType(ForumAvatar)),
              )
              .size,
          32,
        );
        final ownTime = find.text('2026年1月1日 12:02');
        expect(tester.getTopLeft(ownTime).dx, textLeft);
        expect(
          tester.getTopLeft(ownTime).dy,
          lessThan(tester.getTopLeft(childName).dy),
        );
        final c = ProviderScope.containerOf(
          tester.element(find.byType(RemotePostReader)),
        );
        for (final mode in [ThemeMode.dark, ThemeMode.light]) {
          await c.read(themeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
}
