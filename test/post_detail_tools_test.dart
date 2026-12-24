import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/forum_magnets.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/data/magnet_link.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:dio/dio.dart';

import 'forum_live_flow_test.dart' show mount, FixturePlatform;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'javbus_test.dart' show page, body;
import 'support.dart';

const first =
    'magnet:?xt=urn:btih:0123456789012345678901234567890123456789&dn=A%2Bb&tr=https%3A%2F%2Ft.test%2Fa&tr=udp%3A%2F%2Ft.test%3A80';
const second = 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01';
const authorEntry =
    '<div class="nthread_other"><div class="authi"><a class="lz" href="forum.php?mod=viewthread&tid=101&page=1&authorid=77">只看該作者</a></div></div>';

String markup({bool author = false, bool magnets = true}) {
  final source = threadFixture(next: false, signature: '<p>$second</p>')
      .replaceFirst(
        '<p>虚构首楼正文 <b>重点内容</b></p>',
        '<p>虚构首楼正文</p>${magnets ? '<p>$first</p><p><a href="$first"><b>另一种链接文字</b></a></p>' : ''}',
      )
      .replaceFirst(
        '<div class="quote">',
        '${magnets ? '<p>$second</p>' : ''}<div class="quote">',
      );
  return '$authorEntry$source<div id="post_203"><div class="authi"><a class="xw1">${author ? '楼主' : '其他作者'}</a></div><a id="postnum203">#${author ? 3 : 2}</a><div class="t_f"><p>${author ? '楼主的第三楼补充' : '其他用户回复'}</p></div></div>';
}

class ToolsSite extends ForumFixtureSite {
  bool failAuthor = false;
  bool magnets = true;
  @override
  ResponseBody respond(RequestOptions request) {
    if (request.uri.queryParameters['mod'] == 'viewthread') {
      final author = request.uri.queryParameters['authorid'] != null;
      if (author && failAuthor) return body('unavailable', status: 503);
      return body(markup(author: author, magnets: magnets));
    }
    return super.respond(request);
  }
}

class ToolsPlatform extends FixturePlatform {
  final opened = <String>[];
  bool missing = false;
  @override
  Future<void> openMagnet(String link) async {
    if (missing) throw PlatformException(code: 'no_handler');
    opened.add(link);
  }
}

class ThreePageToolsSite extends ToolsSite {
  static String magnet(int page) =>
      'magnet:?xt=urn:btih:${page.toString().padLeft(40, '0')}';

  @override
  ResponseBody respond(RequestOptions request) {
    if (request.uri.queryParameters['mod'] != 'viewthread') {
      return super.respond(request);
    }
    final number = int.parse(request.uri.queryParameters['page'] ?? '1');
    return body('''
<div id="pt"><a href="forum.php?mod=forumdisplay&fid=37">网站建议</a></div>
<span id="thread_subject">虚构三页讨论</span>
<div id="post_${200 + number}"><div class="authi"><a class="xw1">虚构作者</a></div>
<a id="postnum${200 + number}">#${(number - 1) * 15 + 1}</a>
<div class="t_f"><p>${magnet(number)}</p><p>${magnet(1)}</p></div></div>
${number < 3 ? '<div class="pg"><a class="nxt" href="forum.php?mod=viewthread&tid=101&page=${number + 1}">下一页</a></div>' : ''}
''');
  }
}

void main() {
  testWidgets(
    'magnet sheet aggregates all three loaded pages at any scroll position',
    (tester) async {
      final site = ThreePageToolsSite();
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      while (state.reader.next != null) {
        final loading = state.reader.more();
        await tester.pumpAndSettle();
        await loading;
      }
      expect(state.reader.floors, hasLength(3));
      final links = collectForumMagnets(state.reader.floors);
      expect(links.map((link) => link.link), [
        ThreePageToolsSite.magnet(1),
        ThreePageToolsSite.magnet(2),
        ThreePageToolsSite.magnet(3),
      ]);
      final requests = site.adapter.calls.length;
      for (final offset in [state.scroll.position.maxScrollExtent, 0.0]) {
        state.scroll.jumpTo(offset);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('识别下载链接'));
        await tester.pumpAndSettle();
        expect(find.text('已加载链接 · 3'), findsOneWidget);
        expect(find.text('复制全部（3）'), findsOneWidget);
        expect(site.adapter.calls.length, requests);
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
      }
    },
  );

  test(
    'plaintext and named href magnets retain full original bytes and styles',
    () {
      final parsed = JavbusForumParser.thread(
        page(markup(), path: '/forum/forum.php?mod=viewthread&tid=101'),
        'javbus:post:101',
      );
      final spans = parsed.floors.first.content.expand((b) => b.spans).toList();
      expect(spans.where((s) => s.magnet == first), hasLength(2));
      expect(spans.firstWhere((s) => s.text == '另一种链接文字').bold, isTrue);
      expect(parsed.authorOnly?.queryParameters['authorid'], '77');
      final links = collectForumMagnets(parsed.floors);
      expect(links.map((m) => m.link), [first, second]);
      expect(links.first.name, 'A+b');
      expect(links.first.source, '来自 #1 楼');
    },
  );

  test('collection includes loaded comments, excludes signatures, and deduplicates', () {
    final floor = ForumReply(
      id: '1',
      author: 'test',
      body: first,
      floor: 1,
      signature: const [
        ForumBlock(spans: [ForumInline(second, magnet: second)]),
      ],
    );
    expect(collectForumMagnets([floor]).map((m) => m.link), [first]);
    final links = collectForumMagnets(
      [floor],
      comments: {
        '1': [const ForumComment(id: 'c', author: 'test', body: second)],
      },
    );
    expect(links.map((m) => m.link), [first, second]);
    expect(links.last.source, '来自 #1 楼点评');
    expect(magnetRanges('invalid magnet:?xt=urn:btih:nope').toList(), isEmpty);
    expect(magnetRanges('($second).').single.link, second);
    expect(isMagnetLink(first), isTrue);
  });

  test('native filtered pagination retains author and rejects an unfiltered next page', () {
    final source = threadFixture().replaceFirst(
      'tid=101&page=2',
      'tid=101&page=2&authorid=77',
    );
    final parsed = JavbusForumParser.thread(
      page(
        source,
        path: '/forum/forum.php?mod=viewthread&tid=101&page=1&authorid=77',
      ),
      'javbus:post:101',
    );
    expect(parsed.next?.queryParameters['authorid'], '77');
    expect(
      () => JavbusForumParser.thread(
        page(
          threadFixture(),
          path: '/forum/forum.php?mod=viewthread&tid=101&page=1&authorid=77',
        ),
        'javbus:post:101',
      ),
      throwsException,
    );
  });

  testWidgets(
    'inline and list taps open full magnet, long press copies directly, copy all is newline separated',
    (tester) async {
      final site = ToolsSite(), platform = ToolsPlatform();
      addTearDown(site.transport.close);
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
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
      await mount(
        tester,
        site,
        MemoryStore(),
        const Size(412, 892),
        platform: platform,
      );
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getTopLeft(find.text(first).first) + const Offset(16, 10),
      );
      await tester.pumpAndSettle();
      expect(platform.opened, [first]);
      final calls = site.adapter.calls.length;
      await tester.tap(find.byTooltip('识别下载链接'));
      await tester.pumpAndSettle();
      expect(find.text('已加载链接 · 2'), findsOneWidget);
      expect(site.adapter.calls.length, calls);
      expect(find.text('复制并打开'), findsNothing);
      final link = find.text(first).last;
      await tester.longPress(link);
      await tester.pumpAndSettle();
      expect(clipboard, first);
      expect(find.text('复制全部'), findsNothing);
      await tester.tap(find.text('复制全部（2）'));
      await tester.pumpAndSettle();
      expect(clipboard, '$first\n$second');
      platform.missing = true;
      await tester.tap(find.text(second).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('未找到可处理此类链接的应用'), findsOneWidget);
      expect(find.text('已加载链接 · 2'), findsOneWidget);
    },
  );

  testWidgets(
    'native author toggle retains original content and loaded reading position',
    (tester) async {
      final site = ToolsSite();
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      state.scroll.jumpTo(300);
      await tester.pumpAndSettle();
      final before = state.scroll.offset;
      final allCalls = site.adapter.calls.length;
      expect(find.text('看楼主').hitTestable(), findsOneWidget);
      await tester.tap(find.text('看楼主'));
      await tester.pumpAndSettle();
      expect(find.text('看全部'), findsOneWidget);
      expect(state.reader.floors.map((f) => f.floor), [1, 2]);
      expect(site.adapter.calls.last.uri.queryParameters['authorid'], '77');
      state.reader.originalFloorNumbers!.remove('203');
      final reloading = state.reader.refresh(pageUrl: state.reader.current);
      await tester.pumpAndSettle();
      await reloading;
      expect(state.reader.floors.last.floor, isNull);
      await tester.tap(find.text('看全部'));
      await tester.pumpAndSettle();
      expect(state.onlyAuthor, isFalse);
      expect(state.reader.floors.map((f) => f.floor), [1, 2]);
      expect(site.adapter.calls.length, allCalls + 2);
      expect(state.scroll.offset, closeTo(before, 2));
    },
  );

  testWidgets('failed native toggle leaves all content and action unchanged', (
    tester,
  ) async {
    final site = ToolsSite()..failAuthor = true;
    addTearDown(site.transport.close);
    await mount(tester, site, MemoryStore(), const Size(412, 892));
    await tester.tap(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('看楼主'));
    await tester.pumpAndSettle();
    expect(find.text('看楼主'), findsOneWidget);
    expect(find.text('看全部'), findsNothing);
    final state = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    expect(state.reader.floors.map((f) => f.floor), [1, 2]);
  });

  for (final size in [
    const Size(360, 640),
    const Size(892, 412),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets('tools fit $size with large text and empty magnets', (
      tester,
    ) async {
      final site = ToolsSite()..magnets = false;
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), size, scale: 1.6);
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('识别下载链接'));
      await tester.pumpAndSettle();
      expect(find.text('未发现下载链接或疑似 BT 哈希'), findsOneWidget);
      expect(find.textContaining('复制全部'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
