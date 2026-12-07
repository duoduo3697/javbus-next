import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'app_test.dart' show launch, CountingCatalog;
import 'forum_live_flow_test.dart' show mount;
import 'forum_reading_finish_test.dart' show ReadingSite, saveAnchor;
import 'javbus_test.dart' show body;
import 'support.dart';

String longForumList() =>
    '''<div id="threadlist"><table>
${[for (var i = 1; i <= 80; i++) '''<tbody id="normalthread_${100 + i}"><tr><td>
<div class="post_infolist_tit"><a class="s" href="forum.php?mod=viewthread&tid=${100 + i}">列表帖子 $i · 分享最近的观影感受</a></div>
<span class="author"><a>电影爱好者</a></span><span class="dateline" title="2026-12-07 12:00">刚刚</span><span class="reply">32</span>
</td></tr></tbody>'''].join()}</table></div>''';

class LongListSite extends ReadingSite {
  @override
  ResponseBody respond(RequestOptions request) =>
      request.uri.queryParameters['mod'] == 'forumdisplay'
      ? body(longForumList())
      : super.respond(request);
}

ScrollPosition position(WidgetTester tester, Finder list) => tester
    .state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    )
    .position;

void main() {
  testWidgets(
    'forum left-pane return does not refresh or move the reading pane',
    (tester) async {
      final site = LongListSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      saveAnchor(store, '101', 70);
      await mount(tester, site, store, const Size(1280, 800));
      await tester.tap(find.text('列表帖子 1 · 分享最近的观影感受'));
      await tester.pumpAndSettle();
      final reader = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final readingOffset = reader.scroll.offset;
      final requests = site.adapter.calls.length;
      final list = find.byKey(const ValueKey('forum-scroll-2'));
      final scroll = position(tester, list);
      scroll.jumpTo(2400);
      await tester.pumpAndSettle();
      final action = find.byTooltip('回到顶部');
      expect(action, findsOneWidget);
      expect(tester.getCenter(action).dx, lessThan(1280 * 4 / 9));
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(scroll.pixels, 0);
      expect(reader.scroll.offset, readingOffset);
      expect(site.adapter.calls.length, requests);
      expect(find.byTooltip('回到首楼'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'library, favorites and history return without a reload or lost data',
    (tester) async {
      final repo = CountingCatalog(), store = MemoryStore();
      final movies = repo.items
          .where((e) => e.kind == ContentKind.movie)
          .toList();
      for (final movie in movies) {
        await store.setFavorite(movie.id, true, summary: movie);
      }
      store.histories['movie'] = movies.map((e) => e.id).toList();
      await launch(tester, repository: repo, store: store);
      final feed = find.byKey(const PageStorageKey('movies'));
      position(tester, feed).jumpTo(2400);
      await tester.pumpAndSettle();
      final reads = repo.requests[ContentKind.movie];
      await tester.tap(find.byTooltip('回到顶部'));
      await tester.pumpAndSettle();
      expect(position(tester, feed).pixels, 0);
      expect(repo.requests[ContentKind.movie], reads);
      await tester.tap(find.text('收藏').last);
      await tester.pumpAndSettle();
      final favorites = find.byKey(const PageStorageKey('favorites-movie'));
      position(tester, favorites).jumpTo(2400);
      await tester.pumpAndSettle();
      final summaries = repo.summaryReads;
      await tester.tap(find.byTooltip('回到顶部'));
      await tester.pumpAndSettle();
      expect(position(tester, favorites).pixels, 0);
      expect(repo.summaryReads, summaries);
      expect(store.saved.length, movies.length);
      final router = GoRouter.of(tester.element(favorites));
      router.push('/me/history');
      await tester.pumpAndSettle();
      final history = find.byKey(const PageStorageKey('history-movie'));
      position(
        tester,
        history,
      ).jumpTo(position(tester, history).maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('回到顶部'));
      await tester.pumpAndSettle();
      expect(position(tester, history).pixels, 0);
      expect(store.histories['movie']!.length, movies.length);
      expect(tester.takeException(), isNull);
    },
  );
}
