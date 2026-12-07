import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite;
import 'forum_author_badge_test.dart' show badgeTopic, badgeFloor, badgeComment;
import 'support.dart';
import 'forum_reading_finish_test.dart' show finishRestoring;

Finder rich(String value) => find.byWidgetPredicate(
  (w) => w is RichText && w.text.toPlainText() == value,
);

String get rhythmMarkup =>
    '$badgeTopic'
    '${badgeFloor(201, 1, '首楼作者', '42')}'
    '${badgeFloor(202, 2, '普通单行', '43', content: '<p>普通评论单行正文</p>', comments: badgeComment(301, '回复单行', '44').replaceFirst('虚构楼层内回复。', '楼层内回复单行正文'))}'
    '${badgeFloor(203, 3, '普通多行', '43', content: '<p>这是用于检查普通评论多行内容排版间距的虚构文字</p>', comments: badgeComment(302, '回复多行', '44').replaceFirst('虚构楼层内回复。', '这是用于检查楼内回复多行内容排版间距的虚构文字'))}'
    '${badgeFloor(204, 4, '楼主普通单行', '42', content: '<p>楼主普通评论单行正文</p>', comments: badgeComment(303, '楼主回复单行', '42').replaceFirst('虚构楼层内回复。', '楼主楼层内回复单行正文'))}';

void main() {
  testWidgets('old timestamp anchors restore and long comments remain lazy', (
    tester,
  ) async {
    final store = MemoryStore();
    store.values['forum-reading/javbus:post:101'] = jsonEncode({
      'pid': '202',
      'block': -4,
      'offset': 0,
      'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
    });
    final paragraphs = List.generate(200, (i) => '<p>长评论段落 $i</p>').join();
    final site = ForumFixtureSite()
      ..threadMarkup =
          '$rhythmMarkup${badgeFloor(205, 5, '多段评论', '43', content: paragraphs)}';
    addTearDown(site.transport.close);
    await mount(tester, site, store, const Size(412, 900));
    await tester.tap(find.text('虚构帖子 1'));
    await finishRestoring(tester);
    final state = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    expect(state.keys['202:-4']?.currentContext, isNotNull);
    expect(state.restoring, isFalse);
    for (
      var attempt = 0;
      attempt < 20 && rich('长评论段落 0').evaluate().isEmpty;
      attempt++
    ) {
      state.scroll.jumpTo(
        (state.scroll.offset + state.scroll.position.viewportDimension / 2)
            .clamp(0, state.scroll.position.maxScrollExtent),
      );
      await tester.pump();
    }
    expect(rich('长评论段落 0'), findsOneWidget);
    expect(
      find
          .byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().startsWith('长评论段落'),
          )
          .evaluate()
          .length,
      inInclusiveRange(1, 79),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('multi-paragraph comments share the same field gaps', (
    tester,
  ) async {
    final site = ForumFixtureSite()
      ..threadMarkup =
          '$badgeTopic${badgeFloor(201, 1, '首楼作者', '42')}${badgeFloor(202, 2, '多段评论', '43', content: '<p>多段首段正文</p><p>多段末段正文</p>')}';
    addTearDown(site.transport.close);
    await mount(tester, site, MemoryStore(), const Size(412, 900));
    await tester.tap(find.text('虚构帖子 1'));
    await tester.pumpAndSettle();
    final state = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    final time = find.descendant(
      of: find.byKey(state.keys['202:-4']!),
      matching: find.byType(Text),
    );
    expect(
      tester.getRect(rich('多段首段正文')).top -
          tester.getRect(find.text('多段评论')).bottom,
      closeTo(4, .01),
    );
    expect(
      tester.getRect(time).top - tester.getRect(rich('多段末段正文')).bottom,
      closeTo(4, .01),
    );
    expect(tester.takeException(), isNull);
  });

  for (final scale in [.85, 1.0, 1.3, 1.6]) {
    testWidgets(
      'same name/body/time gaps across comment lengths and OP badges at $scale',
      (tester) async {
        final site = ForumFixtureSite()..threadMarkup = rhythmMarkup;
        addTearDown(site.transport.close);
        await mount(
          tester,
          site,
          MemoryStore(),
          const Size(412, 1600),
          scale: scale,
        );
        await tester.tap(find.text('虚构帖子 1'));
        await tester.pumpAndSettle();
        final state = tester.state<RemotePostReaderState>(
          find.byType(RemotePostReader),
        );
        for (final (name, body, pid, comment) in [
          ('普通单行', '普通评论单行正文', '202', false),
          ('普通多行', '这是用于检查普通评论多行内容排版间距的虚构文字', '203', false),
          ('回复单行', '楼层内回复单行正文', '301', true),
          ('回复多行', '这是用于检查楼内回复多行内容排版间距的虚构文字', '302', true),
          ('楼主普通单行', '楼主普通评论单行正文', '204', false),
          ('楼主回复单行', '楼主楼层内回复单行正文', '303', true),
        ]) {
          final label = find.text(name);
          final bodyLabel = rich(body);
          expect(bodyLabel, findsOneWidget);
          final scope = comment
              ? find.byKey(ValueKey('comment-comment_$pid'))
              : find.byKey(state.keys['$pid:-4']!);
          final time = find.descendant(
            of: scope,
            matching: find.byWidgetPredicate(
              (w) => w is Text && w.data?.startsWith('2026年') == true,
            ),
          );
          final nameRect = tester.getRect(label);
          final bodyRect = tester.getRect(bodyLabel);
          final timeRect = tester.getRect(time);
          expect(
            bodyRect.top - nameRect.bottom,
            closeTo(4, .01),
            reason: '$name: name to body',
          );
          expect(
            timeRect.top - bodyRect.bottom,
            closeTo(4, .01),
            reason: '$name: body to time',
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
}
