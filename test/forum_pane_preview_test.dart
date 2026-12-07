import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/forum_panes.dart';
import 'package:jnext/features/forum/forum_reading_bar.dart';
import 'package:jnext/features/forum/post_entry.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite;
import 'forum_reading_finish_test.dart' show ReadingSite, saveAnchor;
import 'javbus_test.dart' show body;
import 'support.dart';

class PreviewSite extends ForumFixtureSite {
  @override
  ResponseBody respond(RequestOptions request) {
    if (request.uri.queryParameters['mod'] == 'forumdisplay') {
      return body('''<div id="threadlist"><table>
${[
        for (var count = 1; count <= 4; count++) '''
<tbody id="normalthread_${100 + count}"><tr><td>
<div class="post_infolist_tit"><a class="s" href="forum.php?mod=viewthread&tid=${100 + count}">预览 $count 张</a></div>
<div class="post_infolist_img">${[for (var i = 0; i < count; i++) '<img src="https://images.example.test/$count-$i.png" width="${i == 0 ? 300 : 1200}" height="${i == 0 ? 1200 : 300}">'].join()}</div>
</td></tr></tbody>''',
      ].join()}
</table></div>''');
    }
    return super.respond(request);
  }
}

void main() {
  testWidgets(
    'resizing an embedded thread hides only its root chrome and keeps its anchor',
    (tester) async {
      final site = ReadingSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      saveAnchor(store, '101', 70);
      await mount(tester, site, store, const Size(1280, 800));
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      final reader = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final anchor = find.text('阅读段落 70，保留完整的长帖子内容用于恢复测试。');
      expect(anchor.hitTestable(), findsOneWidget);
      expect(find.byType(PostEntry), findsOneWidget);
      final requests = site.adapter.calls.length;

      tester.view.physicalSize = const Size(753, 1204);
      await tester.pumpAndSettle();
      expect(find.byType(ModuleHeader), findsNothing);
      expect(find.byType(PostEntry), findsNothing);
      expect(find.byTooltip('关闭详情'), findsOneWidget);
      expect(find.byType(ForumReadingBar), findsOneWidget);
      expect(
        tester.state<RemotePostReaderState>(find.byType(RemotePostReader)),
        same(reader),
      );
      expect(anchor.hitTestable(), findsOneWidget);
      expect(site.adapter.calls.length, requests);
      await tester.drag(find.byType(RemotePostReader), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.byType(RemotePostReader), findsOneWidget);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(find.byType(ModuleHeader), findsOneWidget);
      expect(find.byType(PostEntry), findsOneWidget);
      expect(
        tester.state<RemotePostReaderState>(find.byType(RemotePostReader)),
        same(reader),
      );
      expect(anchor.hitTestable(), findsOneWidget);

      tester.view.padding = const FakeViewPadding(left: 24, right: 24);
      addTearDown(tester.view.resetPadding);
      tester.view.physicalSize = const Size(870, 800);
      await tester.pumpAndSettle();
      expect(find.byType(ModuleHeader), findsNothing);
      expect(find.byType(PostEntry), findsNothing);
      expect(
        tester.state<RemotePostReaderState>(find.byType(RemotePostReader)),
        same(reader),
      );
      tester.view.resetPadding();
      tester.view.physicalSize = const Size(1280, 800);

      // Font scaling can trigger the same layout change without a rotation.
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      await tester.pumpAndSettle();
      expect(find.byType(PostEntry), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(RemotePostReader), findsNothing);
      expect(find.byType(ModuleHeader), findsOneWidget);
      expect(find.byType(PostEntry), findsOneWidget);
      await tester.tap(find.text('收藏').last);
      await tester.pumpAndSettle();
      expect(find.byType(PostEntry), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'suggestions hide their parent app bar in compact detail and reset on exit',
    (tester) async {
      final site = ForumFixtureSite();
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), const Size(1280, 800));
      await tester.tap(find.byTooltip('论坛菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('网站建议').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(753, 1204);
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('关闭详情'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(RemotePostReader), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PostEntry), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(412, 1100), const Size(1280, 1100)]) {
    testWidgets('one, two and three previews share fixed 5:4 cells at $size', (
      tester,
    ) async {
      final site = PreviewSite();
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), size);
      Size? first;
      for (var count = 1; count <= 4; count++) {
        final tile = find.ancestor(
          of: find.text('预览 $count 张'),
          matching: find.byType(PostTile),
        );
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        final images = find.descendant(
          of: tile,
          matching: find.byType(ForumImageView),
        );
        expect(images, findsNWidgets(count.clamp(1, 3)));
        for (final image in images.evaluate()) {
          final cell = tester.getSize(
            find.byElementPredicate((e) => e == image),
          );
          first ??= cell;
          expect(cell, first);
          expect(cell.width / cell.height, closeTo(1.25, .001));
          expect(cell.height, lessThanOrEqualTo(136));
          expect((image.widget as ForumImageView).fit, BoxFit.cover);
        }
      }
      expect(find.text('还有 1 张图片'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'inactive board selection does not hide the active board navigation',
    (tester) async {
      final site = ForumFixtureSite();
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), const Size(1280, 800));
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('互助'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(753, 1204);
      await tester.pumpAndSettle();
      expect(find.byType(PostEntry), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PostEntry)),
      );
      expect(
        container.read(forumSelectionProvider(ForumBoard.discussion)),
        isNotNull,
      );
      expect(container.read(forumTabProvider), ForumBoard.help);
      await tester.tap(find.text('讨论'));
      await tester.pumpAndSettle();
      expect(find.byType(PostEntry), findsNothing);
      await tester.tap(find.byTooltip('关闭详情'));
      await tester.pumpAndSettle();
      expect(find.byType(PostEntry), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
