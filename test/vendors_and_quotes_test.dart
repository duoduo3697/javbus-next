import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/movie_date_groups.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/filter_panel.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';
import 'package:material_ui/material_ui.dart';

import 'forum_live_flow_test.dart' show mount, FixturePlatform;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'javbus_test.dart' show fixture, page, body, client, FixtureAdapter;
import 'support.dart';
import 'taxonomy_flow_test.dart' show launch;

String vendorDetail() => fixture('detail')
    .replaceAll('/studio/demo', '/studio/SameCode')
    .replaceAll('虚构工作室', '同名厂商')
    .replaceFirst(
      '<p><span class="genre">',
      '<p><span class="header">發行商:</span><a href="/label/SameCode">同名厂商</a></p><p><span class="header">系列:</span><a href="/series/SameCode">同名厂商</a></p>'
          '<p><span class="genre">',
    );

FixtureAdapter vendorSite() => FixtureAdapter((request) {
  final path = request.uri.path;
  if (path == '/DEMO-001') return body(vendorDetail());
  if (path.startsWith('/studio/') ||
      path.startsWith('/label/') ||
      path.startsWith('/series/')) {
    final scope = path.split('/').take(3).join('/');
    return body(
      path.endsWith('/7')
          ? '<div id="waterfall"><a class="movie-box" href="/DEMO-003"><img title="厂商后页作品"></a></div>'
          : fixture('list').replaceAll('/page/7', '$scope/7'),
    );
  }
  return body(fixture('list'));
});

class QuotePlatform extends FixturePlatform {
  final opened = <Uri>[];
  @override
  Future<void> openExternal(Uri uri) async => opened.add(uri);
}

void main() {
  test(
    'vendor metadata preserves separate identities and rejects invalid links',
    () {
      final item = JavbusParser.detail(
        page(vendorDetail(), path: '/DEMO-001'),
        'javbus:movie:DEMO-001',
      );
      expect(item.movieInfo!.vendors['制作商']!.id, 'javbus:studio:SameCode');
      expect(item.movieInfo!.vendors['发行商']!.id, 'javbus:label:SameCode');
      final invalid = JavbusParser.detail(
        page(
          vendorDetail()
              .replaceAll(
                '/studio/SameCode',
                'https://outside.example/studio/SameCode',
              )
              .replaceAll('/label/SameCode', '/uncensored/label/SameCode')
              .replaceAll('/series/SameCode', '/uncensored/series/SameCode'),
          path: '/DEMO-001',
        ),
        'javbus:movie:DEMO-001',
      );
      expect(invalid.movieInfo!.vendors, isEmpty);
      expect(invalid.movieInfo!.fields['制作商'], '同名厂商');
      expect(
        JavbusParser.taxonomyUri('javbus:studio:SameCode')!.path,
        '/studio/SameCode',
      );
      expect(
        JavbusParser.taxonomyUri('javbus:label:SameCode')!.path,
        '/label/SameCode',
      );
      expect(
        JavbusParser.taxonomyUri('javbus:studio:../../label/other'),
        isNull,
      );
    },
  );

  test('vendor reads all movies per request, preserves session and preference, scopes pagination', () async {
    final adapter = vendorSite();
    final connection = client(adapter);
    addTearDown(connection.close);
    await connection.cookies.saveFromResponse(
      Uri.parse('https://www.javbus.com/'),
      [
        Cookie('existmag', 'mag')..path = '/',
        Cookie('fixture_session', 'synthetic-only')..path = '/',
      ],
    );
    final repository = JavbusCatalogRepository(
      MemoryStore(),
      client: connection,
    );
    for (final type in ['studio', 'label', 'series']) {
      final query = FeedQuery(
        ContentKind.movie,
        filter: 'javbus:$type:SameCode',
      );
      final first = await repository.fetch(query, 0);
      expect(first.items, hasLength(2));
      expect(first.nextUrl!.path, '/$type/SameCode/7');
      final last = await repository.fetch(query, 1, pageUrl: first.nextUrl);
      expect(last.items.single.id, 'javbus:movie:DEMO-003');
      expect(last.nextPage, isNull);
      expect(adapter.calls.last.headers['cookie'], contains('existmag=all'));
      expect(
        adapter.calls.last.headers['cookie'],
        contains('fixture_session=synthetic-only'),
      );
      await expectLater(
        repository.fetch(
          query,
          1,
          pageUrl: Uri.parse(
            'https://www.javbus.com/${type == 'studio' ? 'label' : 'studio'}/SameCode/7',
          ),
        ),
        throwsA(isA<CatalogFailure>()),
      );
    }
    await repository.fetch(const FeedQuery(ContentKind.movie), 0);
    expect(adapter.calls.last.headers['cookie'], contains('existmag=all'));
    expect(
      adapter.calls.last.headers['cookie'],
      isNot(contains('existmag=mag')),
    );
  });

  for (final size in [const Size(360, 640), const Size(1280, 800)]) {
    testWidgets(
      'movie vendor fields open independent scoped lists and return at $size',
      (tester) async {
        final adapter = vendorSite();
        await launch(tester, adapter, scale: 1.6);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ItemCard).hitTestable().first);
        await tester.pumpAndSettle();
        for (final role in ['制作商', '发行商', '系列']) {
          final field = find.byKey(ValueKey('movie-field-$role'));
          await tester.scrollUntilVisible(
            field,
            250,
            scrollable: find.byType(Scrollable).last,
          );
          await Scrollable.ensureVisible(tester.element(field), alignment: .3);
          await tester.pumpAndSettle();
          await tester.tap(field);
          await tester.pumpAndSettle();
          expect(find.text('$role · 同名厂商'), findsOneWidget);
          void checkLayout() {
            expect(
              find.byType(MovieDateGroups),
              role == '系列' ? findsNothing : findsOneWidget,
            );
            if (role == '系列') {
              final card = tester.widget<ItemCard>(find.byType(ItemCard).first);
              expect(card.showReleaseDate, isTrue);
              expect(card.item.releaseDate, '2026-01-01');
            }
          }

          checkLayout();
          final scope = {
            '制作商': 'studio',
            '发行商': 'label',
            '系列': 'series',
          }[role]!;
          expect(
            adapter.calls.any((r) => r.uri.path == '/$scope/SameCode'),
            isTrue,
          );
          final filter = find.byTooltip('筛选影片');
          final summary = find.descendant(
            of: find.byType(ContentFeed),
            matching: find.byType(FilterSummary, skipOffstage: false),
            skipOffstage: false,
          );
          expect(find.byType(MovieRangeSelect), findsNothing);
          expect(tester.getSize(summary).height, 0);
          expect(tester.getCenter(filter).dx, greaterThan(size.width / 2));
          await tester.tap(filter);
          await tester.pumpAndSettle();
          expect(find.byType(FilterPanel), findsOneWidget);
          expect(find.text('应用'), findsNothing);
          await tester.tap(find.text('全部影片'));
          await tester.pumpAndSettle();
          expect(find.byType(FilterPanel), findsNothing);
          expect(
            tester
                .widget<ContentFeed>(find.byType(ContentFeed))
                .fixedMovieRange,
            MovieRange.all,
          );
          expect(find.text('全部影片'), findsOneWidget);
          expect(
            adapter.calls
                .lastWhere((r) => r.uri.path == '/$scope/SameCode')
                .headers['cookie'],
            contains('existmag=all'),
          );
          checkLayout();
          await tester.tap(find.text('重置'));
          await tester.pumpAndSettle();
          expect(tester.getSize(summary).height, 0);
          expect(
            tester
                .widget<ContentFeed>(find.byType(ContentFeed))
                .fixedMovieRange,
            MovieRange.magnet,
          );
          checkLayout();
          await tester.drag(
            find.byType(CustomScrollView).last,
            const Offset(0, -1800),
          );
          await tester.pumpAndSettle();
          expect(
            adapter.calls.any((r) => r.uri.path == '/$scope/SameCode/7'),
            isTrue,
          );
          expect(
            adapter.calls
                .lastWhere((r) => r.uri.path == '/$scope/SameCode/7')
                .headers['cookie'],
            contains('existmag=mag'),
          );
          expect(find.text('厂商后页作品'), findsOneWidget);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.label == '影片详情',
            ),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  const quotes =
      '<div class="quote"><blockquote><p><a href="https://example.test/forum.php?mod=redirect&amp;goto=findpost&amp;pid=77">原作者 发表于 2026-01-01 12:00</a></p><p><a href="https://example.test/quote">原文中的普通链接</a></p><p>第一段原文</p>'
      '<div class="quote"><blockquote>嵌套原文</blockquote></div><p>最后一段原文</p></blockquote></div>'
      '<div class="quote"><blockquote>第二段独立引用</blockquote></div>';
  String quotedThread() => threadFixture(next: false).replaceFirst(
    '<div class="quote"><blockquote>引用文本 <a href="https://example.test/quote">原链接</a></blockquote></div>',
    quotes,
  );

  test('quote groups keep paragraphs and nesting together but separate adjacent references', () {
    final parsed = JavbusForumParser.thread(
      page(quotedThread(), path: '/forum/forum.php?mod=viewthread&tid=101'),
      'javbus:post:101',
    );
    final content = parsed.floors.first.content;
    expect(content.where((b) => b.quoted).map((b) => b.quoteId), [
      1,
      1,
      1,
      1,
      1,
      2,
    ]);
    expect(
      content.where((b) => !b.quoted).every((b) => b.quoteId == null),
      isTrue,
    );
  });

  testWidgets(
    'quotes retain full source and links while inline replies use the shared plain layout',
    (tester) async {
      final site = ForumFixtureSite()..threadMarkup = quotedThread();
      addTearDown(site.transport.close);
      final platform = QuotePlatform();
      await mount(
        tester,
        site,
        MemoryStore(),
        const Size(412, 892),
        platform: platform,
      );
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final quote = find.byKey(const ValueKey('quote-201-1'));
      expect(quote, findsOneWidget);
      for (final text in [
        '原作者 发表于 2026-01-01 12:00',
        '第一段原文',
        '嵌套原文',
        '最后一段原文',
      ]) {
        expect(
          find.descendant(of: quote, matching: find.text(text)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: quote, matching: find.text('第二段独立引用')),
        findsNothing,
      );
      expect(find.text('第二段独立引用'), findsOneWidget);
      await tester.tapAt(
        tester.getTopLeft(find.text('原作者 发表于 2026-01-01 12:00')) +
            const Offset(10, 10),
      );
      await tester.pumpAndSettle();
      expect(platform.opened, isEmpty);
      await tester.tapAt(
        tester.getTopLeft(find.text('原文中的普通链接')) + const Offset(10, 10),
      );
      await tester.pumpAndSettle();
      expect(platform.opened, [Uri.parse('https://example.test/quote')]);
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      expect(state.reader.comments['201']!.visible, 2);
      await tester.scrollUntilVisible(
        find.text('虚构点评 1'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      final comment = find.byKey(const ValueKey('comment-comment_fixture_1'));
      expect(
        tester
            .widgetList<Container>(
              find.descendant(of: comment, matching: find.byType(Container)),
            )
            .where((widget) => widget.constraints?.maxWidth != 32),
        isEmpty,
      );
      final quoteColor =
          (tester.widget<Container>(quote).decoration! as BoxDecoration).color;
      expect(quoteColor, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved anchors inside an old separate quote block remain reachable',
    (tester) async {
      final site = ForumFixtureSite()..threadMarkup = quotedThread();
      addTearDown(site.transport.close);
      final store = MemoryStore();
      store.values['forum-reading/javbus:post:101'] = jsonEncode({
        'pid': '201',
        'block': 2,
        'offset': 0,
        'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
      });
      await mount(tester, site, store, const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final anchor = find.byKey(state.keys['201:2']!);
      final reader = find.byKey(const ValueKey('reader-javbus:post:101'));
      final top = tester.getTopLeft(reader).dy;
      if (state.scroll.offset >= state.scroll.position.maxScrollExtent - 1) {
        // A compact last page can reach its end before the old block reaches top.
        expect(
          tester.getTopLeft(anchor).dy,
          inInclusiveRange(top, tester.getBottomLeft(reader).dy),
        );
      } else {
        expect(tester.getTopLeft(anchor).dy, closeTo(top, 24));
      }
      expect(state.scroll.offset, greaterThan(0));
    },
  );
}
