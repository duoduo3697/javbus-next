import 'dart:convert';

import 'package:dio/dio.dart' show RequestOptions, ResponseBody;
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/profile/profile_widgets.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, listFixture, threadFixture;
import 'javbus_test.dart' show body, page;
import 'support.dart';

const id = 'javbus:post:101';
const avatar = 'https://images.example.test/author.jpg';

class SummarySite extends ForumFixtureSite {
  SummarySite({this.linked = true, this.views = true});
  final bool linked, views;
  @override
  ResponseBody respond(RequestOptions request) {
    if (request.uri.queryParameters['mod'] != 'forumdisplay') {
      return super.respond(request);
    }
    var html = listFixture(next: false);
    if (linked) {
      html = html.replaceFirst(
        '<a>虚构作者',
        '<a href="home.php?mod=space&uid=42">虚构作者',
      );
    }
    if (!views) html = html.replaceFirst('<span class="views">12</span>', '');
    return body(html);
  }
}

void main() {
  test('only first floor or verified publisher supplies the thread identity', () {
    CatalogItem parse(
      String extra, {
      bool later = false,
      bool filtered = false,
    }) {
      final markup = threadFixture(second: later, next: false)
          .replaceFirst(
            '<div class="authi">',
            '<div class="avatar"><img data-src="$avatar"></div><div class="authi">',
          )
          .replaceFirst(
            'class="xw1"',
            'class="xw1" href="home.php?mod=space&uid=42"',
          );
      return JavbusForumParser.thread(
        page(
          '$extra$markup',
          path:
              '/forum/forum.php?mod=viewthread&tid=101&page=${later ? 2 : 1}${filtered ? "&authorid=42" : ""}',
        ),
        id,
      ).item;
    }

    final first = parse(
      '<div class="nthread_other"><span class="views">查看：1,286</span></div>',
    );
    expect(first.authorAvatarUrl, avatar);
    expect(first.authorId, '42');
    expect(first.postViews, '1,286');
    expect(parse('', later: true).authorAvatarUrl, isNull);
    expect(parse('', filtered: true).authorId, isNull);
    expect(parse('<div class="views">666</div>').postViews, isNull);
    expect(
      parse('<div class="nthread_other"><span class="views">0</span></div>')
          .postViews,
      '0',
    );
    expect(
      parse('', later: true).withPostFallback(first).authorAvatarUrl,
      avatar,
    );
    expect(
      parse('', later: true).withPostFallback(first).subtitle,
      first.subtitle,
    );
  });

  test('thread refresh preserves listing views and prefers a newer explicit count', () async {
    final site = SummarySite();
    addTearDown(site.transport.close);
    final repo = JavbusForumRepository(site.transport);
    await repo.fetch(
      const FeedQuery(ContentKind.post, board: ForumBoard.discussion),
      0,
    );
    expect((await repo.thread(id)).item.postViews, '12');
    expect(repo.find(id)?.authorId, '42');
    site.threadMarkup =
        '<div class="nthread_other"><span class="views">17</span></div>${threadFixture(next: false)}';
    expect((await repo.thread(id)).item.postViews, '17');
    site.threadMarkup = threadFixture(second: true, next: false);
    expect(
      (await repo.thread(
        id,
        pageUrl: JavbusForumParser.threadUri(id, page: 2),
      )).item.postViews,
      '17',
    );
    expect(site.adapter.calls, hasLength(4));
  });

  test(
    'cold summaries restore validated avatar, author and views locally',
    () async {
      final store = MemoryStore();
      final site = SummarySite(views: false);
      addTearDown(site.transport.close);
      final forum = JavbusForumRepository(site.transport);
      final repo = JavbusCatalogRepository(
        store,
        client: site.transport,
        forum: forum,
      );
      final data = {
        'title': '示例',
        'subtitle': '讨论 · 虚构作者',
        'authorId': '42',
        'authorAvatarUrl': avatar,
        'board': 2,
        'views': '123',
        'page': JavbusForumParser.threadUri(id).toString(),
      };
      store.values['catalog-summary/$id'] = jsonEncode(data);
      final saved = await repo.summary(id);
      expect(saved?.authorAvatarUrl, avatar);
      expect(saved?.authorId, '42');
      expect(saved?.postViews, '123');
      expect(site.adapter.calls, isEmpty);
      await forum.fetch(
        const FeedQuery(ContentKind.post, board: ForumBoard.discussion),
        0,
      );
      final merged = await repo.summary(id);
      expect(merged?.authorAvatarUrl, avatar);
      expect(merged?.postViews, '123');
      store.values['catalog-summary/$id'] = jsonEncode({
        ...data,
        'authorId': '43',
      });
      expect((await repo.summary(id))?.authorAvatarUrl, isNull);
      store.values['catalog-summary/$id'] = jsonEncode({
        ...data,
        'authorAvatarUrl': 'file:///private',
        'views': '未知',
      });
      expect((await repo.summary(id))?.authorAvatarUrl, isNull);
      expect((await repo.summary(id))?.postViews, isNull);
      expect(site.adapter.calls, hasLength(1));
    },
  );

  for (final linked in [true, false]) {
    testWidgets(
      'card avatar lines up with title and repeat opens preserve count, linked=$linked',
      (t) async {
        final site = SummarySite(linked: linked, views: linked)
          ..threadMarkup = threadFixture(next: false);
        addTearDown(site.transport.close);
        await mount(t, site, MemoryStore(), const Size(402, 850));
        final title = find.text('虚构帖子 1');
        final card = find.byType(PostTile).first;
        final face = find.descendant(
          of: card,
          matching: find.byType(PersonAvatar),
        );
        expect(t.getTopLeft(face).dx, t.getTopLeft(title).dx);
        expect(
          t
                  .getTopLeft(
                    find.textContaining('虚构作者', findRichText: true).first,
                  )
                  .dx -
              t.getTopRight(face).dx,
          8,
        );
        if (linked) {
          expect(
            t.getSize(
              find.descendant(of: card, matching: find.byType(ForumAvatar)),
            ),
            const Size.square(48),
          );
        }
        for (var i = 0; i < 2; i++) {
          await t.tap(title);
          await t.pumpAndSettle();
          expect(
            find.textContaining('次浏览'),
            linked ? findsOneWidget : findsNothing,
          );
          if (linked) expect(find.textContaining('12 次浏览'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.text('网站建议'),
            ),
            findsOneWidget,
          );
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
        }
      },
    );
  }
}
