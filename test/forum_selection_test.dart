import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/features/forum/post_reader.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'forum_reading_finish_test.dart' show ReadingSite, saveAnchor;
import 'support.dart';

const selectedParagraph = 'alpha bravo charlie delta';
Finder paragraph(String text) => find.byWidgetPredicate(
  (w) => w is RichText && w.text.toPlainText() == text,
);

void main() {
  testWidgets(
    'long press selects the touched word and can extend across paragraphs before copying',
    (tester) async {
      final site = ForumFixtureSite()
        ..threadMarkup = threadFixture(next: false).replaceFirst(
          '<p>虚构首楼正文 <b>重点内容</b></p>',
          '<p>$selectedParagraph</p><p>second paragraph omega</p>',
        );
      addTearDown(site.transport.close);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await mount(tester, site, MemoryStore(), const Size(1280, 800));
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      final text = paragraph(selectedParagraph);
      await tester
          .state<RemotePostReaderState>(find.byType(RemotePostReader))
          .scroll
          .position
          .ensureVisible(tester.renderObject(text));
      await tester.pumpAndSettle();
      final render = tester.renderObject<RenderParagraph>(text);
      final box = render
          .getBoxesForSelection(
            const TextSelection(baseOffset: 12, extentOffset: 19),
          )
          .first
          .toRect();
      await tester.longPressAt(render.localToGlobal(box.center));
      await tester.pumpAndSettle();
      expect(find.text('复制全部'), findsOneWidget);
      await tester.tap(find.text('选中复制'));
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      expect(
        state.selectionDelegate.getSelectedContent()?.plainText,
        'charlie',
      );
      for (final view in tester.widgetList<PageView>(find.byType(PageView))) {
        if (view.controller?.hasClients ?? false) {
          expect(view.controller!.page, closeTo(0, .001));
        }
      }
      final next = tester.renderObject<RenderParagraph>(
        paragraph('second paragraph omega'),
      );
      final end = next
          .getBoxesForSelection(
            const TextSelection(baseOffset: 17, extentOffset: 22),
          )
          .first
          .toRect();
      state.selectionDelegate.dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forEnd(
          globalPosition: next.localToGlobal(end.center),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        state.selectionDelegate.getSelectedContent()?.plainText,
        contains('second paragraph'),
      );
      await tester.tap(find.text('复制').last);
      await tester.pumpAndSettle();
      expect(copied, startsWith('charlie'));
      expect(copied, contains('delta\nsecond paragraph'));
      expect(
        tester.getSize(find.byKey(const ValueKey('copy-feedback'))).width,
        lessThan(200),
      );
      expect(find.text('已复制'), findsOneWidget);
      expect(state.selectionDelegate.getSelectedContent(), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'expanding split detail saves the current anchor and hides module navigation',
    (tester) async {
      final site = ReadingSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      saveAnchor(store, '101', 70);
      await mount(tester, site, store, const Size(1280, 800));
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      final original = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final offset = original.scroll.offset;
      await tester.tap(find.byTooltip('展开详情'));
      await tester.pumpAndSettle();
      expect(find.byType(PostPage), findsOneWidget);
      expect(find.byType(ModuleHeader), findsNothing);
      expect(find.byType(PostTile), findsNothing);
      expect(
        find.text('阅读段落 70，保留完整的长帖子内容用于恢复测试。').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ModuleHeader), findsOneWidget);
      expect(
        tester.state<RemotePostReaderState>(find.byType(RemotePostReader)),
        same(original),
      );
      expect(original.scroll.offset, closeTo(offset, 1));
      expect(tester.takeException(), isNull);
    },
  );
}
