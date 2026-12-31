import 'dart:async';
import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/features/forum/forum_reading_bar.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture, listFixture;
import 'javbus_test.dart' show body;
import 'post_detail_tools_test.dart' show ToolsSite, authorEntry;
import 'support.dart';

class ReadingSite extends ToolsSite {
  @override
  ResponseBody respond(RequestOptions request) {
    final params = request.uri.queryParameters;
    if (params['mod'] == 'viewthread') {
      final author = params['authorid'] != null;
      final paragraphs = List.generate(
        100,
        (i) => '<p>阅读段落 $i，保留完整的长帖子内容用于恢复测试。</p>',
      ).join();
      return body(
        '$authorEntry${threadFixture(next: false).replaceFirst('<p>虚构首楼正文', '$paragraphs<p>虚构首楼正文').replaceFirst('虚构讨论标题', '讨论 ${params['tid']} ${author ? '楼主' : '全部'}')}',
      );
    }
    if (params['mod'] == 'forumdisplay') {
      return body(
        listFixture(next: false).replaceFirst(
          '</table>',
          '<tbody id="normalthread_102"><tr><td><div class="post_infolist_tit"><a class="s" href="forum.php?mod=viewthread&tid=102">虚构帖子 2</a></div></td></tr></tbody></table>',
        ),
      );
    }
    return super.respond(request);
  }
}

class DelayedVisitStore extends MemoryStore {
  final visiting = Completer<void>();
  @override
  Future<void> visit(String id, String kind, {CatalogItem? summary}) async {
    await visiting.future;
    await super.visit(id, kind, summary: summary);
  }
}

class FirstPageSite extends ForumFixtureSite {
  bool failFirst = true;
  @override
  ResponseBody respond(RequestOptions request) {
    if (request.uri.queryParameters['mod'] == 'viewthread' &&
        request.uri.queryParameters['page'] != '2' &&
        failFirst) {
      return body('unavailable', status: 503);
    }
    return super.respond(request);
  }
}

void saveAnchor(MemoryStore store, String id, int block) {
  store.values['forum-reading/javbus:post:$id'] = jsonEncode({
    'pid': '201',
    'block': block,
    'offset': 0,
    'page':
        'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=$id&page=1',
  });
}

Future<int> finishRestoring(WidgetTester tester) async {
  var hidden = 0;
  for (var i = 0; i < 200; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    for (final page in tester.widgetList<PageView>(find.byType(PageView))) {
      final controller = page.controller;
      if (controller != null && controller.hasClients) {
        expect(
          controller.page,
          closeTo(0, .001),
          reason: 'Reading restoration must not scroll the outer forum tabs',
        );
      }
    }
    final reader = find.byType(RemotePostReader, skipOffstage: false);
    if (reader.evaluate().isEmpty) continue;
    final state = tester.state<RemotePostReaderState>(reader);
    if (!state.restoring && !state.switching) return hidden;
    if (state.reader.item != null && state.restoring) {
      hidden++;
      expect(find.byKey(ValueKey('reader-${state.widget.id}')), findsNothing);
      final held = find.byKey(const ValueKey('reader-held-frame'));
      if (held.evaluate().isNotEmpty) {
        expect(tester.widget<RawImage>(held).image!.width, greaterThan(0));
      } else {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is CircularProgressIndicator &&
                widget.semanticsLabel == '正在恢复阅读位置',
          ),
          findsOneWidget,
        );
      }
    }
  }
  fail('Reading position did not finish restoring');
}

void main() {
  testWidgets(
    'floating first-floor action keeps the reading bar stable without rereading',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final site = ReadingSite();
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), const Size(1280, 800));
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final bar = find.byType(ForumReadingBar);
      final reply = find.byTooltip('写回复');
      final favorite = find.byType(FavoriteButton);
      expect(favorite, findsOneWidget);
      expect(find.descendant(of: bar, matching: favorite), findsOneWidget);
      final favoriteBounds = tester.getRect(favorite);
      expect(favoriteBounds.size, const Size(48, 48));
      expect(tester.getRect(bar).right - favoriteBounds.right, 12);
      final originalBounds = tester.getRect(reply);
      expect(find.byTooltip('回到首楼').hitTestable(), findsNothing);
      expect(originalBounds.height, greaterThanOrEqualTo(48));
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('写回复').last)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      semantics.dispose();
      state.scroll.jumpTo(state.scroll.position.viewportDimension * 3);
      await tester.pumpAndSettle();
      final before = site.adapter.calls.length, controller = state.reader;
      expect(find.byTooltip('回到首楼').hitTestable(), findsOneWidget);
      expect(tester.getRect(favorite), favoriteBounds);
      expect(
        tester.getBottomRight(find.byTooltip('回到首楼')).dy,
        lessThan(tester.getTopLeft(bar).dy),
      );
      expect(
        tester.getRect(bar).width,
        tester.getSize(find.byType(RemotePostReader)).width,
      );
      await tester.tap(find.byTooltip('回到首楼'));
      await tester.pumpAndSettle();
      expect(state.scroll.offset, 0);
      expect(state.reader, same(controller));
      expect(site.adapter.calls.length, before);
      expect(find.byTooltip('回到首楼').hitTestable(), findsNothing);
      expect(tester.getRect(reply), originalBounds);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('missing first page fails in place and can be read on retry', (
    tester,
  ) async {
    final site = FirstPageSite(), store = MemoryStore();
    addTearDown(site.transport.close);
    store.values['forum-reading/javbus:post:101'] = jsonEncode({
      'pid': '202',
      'block': -1,
      'offset': 0,
      'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=2',
    });
    await mount(tester, site, store, const Size(412, 892));
    await tester.tap(find.text('虚构帖子 1'));
    await tester.pumpAndSettle();
    final state = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    final reader = state.reader, position = state.scroll.offset;
    await tester.tap(find.byTooltip('回到首楼'));
    await tester.pumpAndSettle();
    expect(state.reader, same(reader));
    expect(state.scroll.offset, position);
    expect(state.reader.error, isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byTooltip('回到首楼').hitTestable(), findsOneWidget);
    site.failFirst = false;
    await tester.tap(find.byTooltip('回到首楼'));
    await tester.pumpAndSettle();
    expect(state.reader.current!.queryParameters['page'], '1');
    expect(state.reader.floors.any((f) => f.floor == 1), isTrue);
    expect(state.scroll.offset, 0);
    expect(find.byTooltip('回到首楼').hitTestable(), findsNothing);
    expect(site.adapter.calls.every((r) => r.method == 'GET'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'switching read threads conceals intermediate scroll scans and retains anchors',
    (tester) async {
      final site = ReadingSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      saveAnchor(store, '101', 70);
      saveAnchor(store, '102', 60);
      await mount(tester, site, store, const Size(1280, 800));
      for (final (title, block) in [('虚构帖子 1', 70), ('虚构帖子 2', 60)]) {
        await tester.tap(find.text(title));
        expect(await finishRestoring(tester), greaterThanOrEqualTo(1));
        await tester.pumpAndSettle();
        expect(
          find.text('阅读段落 $block，保留完整的长帖子内容用于恢复测试。').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'author and all views conceal restoration and retain the all-view anchor',
    (tester) async {
      final site = ReadingSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      saveAnchor(store, '101', 70);
      await mount(tester, site, store, const Size(1280, 800));
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final before = state.scroll.offset;
      final author = state.toggleAuthor();
      await finishRestoring(tester);
      await author;
      expect(state.onlyAuthor, isTrue);
      final all = state.toggleAuthor();
      expect(await finishRestoring(tester), greaterThanOrEqualTo(1));
      await all;
      await tester.pumpAndSettle();
      expect(state.onlyAuthor, isFalse);
      expect(state.scroll.offset, closeTo(before, 2));
    },
  );

  testWidgets(
    'read title updates even when the reader leaves before the history write completes',
    (tester) async {
      final site = ToolsSite(), store = DelayedVisitStore();
      addTearDown(site.transport.close);
      await mount(tester, site, store, const Size(412, 892));
      Color color() => tester.widget<Text>(find.text('虚构帖子 1')).style!.color!;
      final context = tester.element(find.byType(PostTile).first);
      final colors = context.theme.colors;
      expect(color(), colors.foreground);
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      store.visiting.complete();
      await tester.pumpAndSettle();
      expect(color(), colors.mutedForeground);
      await store.removeHistory('post');
      ProviderScope.containerOf(tester.element(find.byType(PostTile).first))
          .invalidate(browsingProvider('post'));
      await tester.pumpAndSettle();
      expect(color(), colors.foreground);
    },
  );

  testWidgets(
    'terminal footer is compact and clears the reply action with large text',
    (tester) async {
      final site = ToolsSite();
      addTearDown(site.transport.close);
      await mount(
        tester,
        site,
        MemoryStore(),
        const Size(360, 800),
        scale: 1.6,
      );
      await tester.tap(find.text('虚构帖子 1'));
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      state.scroll.jumpTo(state.scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('回复已全部加载'), findsNothing);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(state.viewport)),
      );
      await gesture.moveBy(const Offset(0, -80));
      await gesture.moveBy(const Offset(0, -32));
      await tester.pump();
      final footer = tester.getRect(find.text('回复已全部加载'));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('回复已全部加载'), findsNothing);
      final viewport = tester.getRect(
        find.byKey(const ValueKey('reader-javbus:post:101')),
      );
      expect(viewport.bottom - footer.bottom, lessThanOrEqualTo(45));
      expect(
        footer.overlaps(tester.getRect(find.byType(ForumReadingBar))),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
