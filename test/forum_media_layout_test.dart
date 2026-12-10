import 'dart:typed_data';
import 'dart:convert';
import 'dart:async';

import 'package:flutter/rendering.dart';

import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/forum_media_table.dart';
import 'package:jnext/features/forum/forum_magnets.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'javbus_test.dart' show page;
import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'support.dart';

import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

const indexMarkup = '''<p>索引前</p><table><tr>
<td><img src="https://images.example.test/one.png"></td>
<td><a href="forum.php?mod=viewthread&tid=201">虚构演员甲</a></td>
<td><img src="https://images.example.test/two.png" width="125" height="125"></td>
<td><a href="forum.php?mod=viewthread&tid=202">虚构演员乙</a><br><a href="forum.php?mod=viewthread&tid=203">补充帖子</a></td>
</tr></table><p>索引后</p>''';

List<ForumBlock> parse(String source, {bool tables = true}) {
  final p = page('<div id="content">$source</div>');
  return JavbusForumParser.content(
    p.document.querySelector('#content')!,
    p.uri,
    preserveTables: tables,
  );
}

Future<Uint8List> bitmap(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = Colors.red,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  picture.dispose();
  return bytes.buffer.asUint8List();
}

Widget shell(Widget child, {double scale = 1}) => FTheme(
  data: AppTheme.light,
  child: MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(body: child),
    ),
  ),
);

void main() {
  test(
    'table pairs retain links, dimensions, cache and legacy anchor indexes',
    () {
      final blocks = parse(indexMarkup);
      final table = blocks[1];
      expect(table.table!.rows.single, hasLength(4));
      expect(table.table!.indexItems, hasLength(2));
      expect(table.table!.indexItems!.last.text, hasLength(2));
      expect(
        table
            .table!
            .indexItems!
            .last
            .text
            .last
            .spans
            .single
            .link!
            .queryParameters['tid'],
        '203',
      );
      expect(table.leaves.first.image!.width, isNull);
      expect(table.leaves.where((b) => b.image != null).last.image!.width, 125);
      final legacy = parse(indexMarkup, tables: false);
      expect(blocks.last.sourceIndex, legacy.last.sourceIndex);
      expect(table.leaves.map((b) => b.sourceIndex), [1, 2, 3, 4, 5]);
      final restored = CacheSnapshots.decodeBlock(CacheSnapshots.block(table));
      expect(restored.sourceSpan, 5);
      expect(
        restored.table!.indexItems!.last.text.last.spans.single.link,
        table.table!.indexItems!.last.text.last.spans.single.link,
      );
      expect(
        restored.leaves.where((b) => b.image != null).last.image!.height,
        125,
      );
      expect(
        CacheSnapshots.decodeBlock({
          'spans': [],
          'image': null,
          'quoted': false,
          'quoteId': null,
        }).table,
        isNull,
      );
    },
  );

  test('ordinary and merged tables remain tables; media links and long ratios survive', () {
    final blocks = parse(
      '<table><tr><td rowspan="2">甲</td><td>乙</td></tr><tr><td>丙</td></tr></table><p>之后</p>',
    );
    expect(blocks.first.table!.indexItems, isNull);
    expect(blocks.first.table!.rows.first.first.rows, 2);
    expect(
      blocks.last.sourceIndex,
      parse(
        '<table><tr><td rowspan="2">甲</td><td>乙</td></tr><tr><td>丙</td></tr></table><p>之后</p>',
        tables: false,
      ).last.sourceIndex,
    );
    final image = parse(
      '<a href="forum.php?mod=viewthread&tid=202"><img src="/a.png" width="100" height="2000"></a>',
    ).single;
    expect(image.image!.aspectRatio, .05);
    expect(image.imageLink!.queryParameters['tid'], '202');
    final quoted = parse(
      '<blockquote><b><table><tr><td>引用表格</td></tr></table></b></blockquote>',
    ).single;
    expect(quoted.quoted, isTrue);
    expect(quoted.leaves.single.quoted, isTrue);
    expect(quoted.leaves.single.spans.single.bold, isTrue);
    final css = parse('<img src="/a.png" style="width: 80px; height: 100px">')
        .single
        .image!;
    expect(css.width, 80);
    expect(css.height, 100);
    final magnet = 'magnet:?xt=urn:btih:${'a' * 40}';
    final table = parse('<table><tr><td>$magnet</td></tr></table>');
    final links = collectForumMagnets([
      ForumReply(id: '1', author: '虚构', body: '', content: table, floor: 1),
    ]);
    expect(links.single.link, magnet);
    final linked = parse('<a href="$magnet"><img src="/a.png"></a>');
    expect(
      collectForumMagnets([
        ForumReply(id: '2', author: '虚构', body: '', floor: 1, content: linked),
      ]).single.link,
      magnet,
    );
  });

  for (final width in [320.0, 412.0, 680.0]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('index pairs reflow and stay clickable at $width / $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var target = '';
        await tester.pumpWidget(
          shell(
            ForumMediaTable(
              table: parse(indexMarkup)[1].table!,
              builder: (b) => b.image != null
                  ? const ColoredBox(key: ValueKey('avatar'), color: Colors.red)
                  : Column(
                      children: [
                        for (final s in b.spans)
                          TextButton(
                            onPressed: () => target = s.link.toString(),
                            child: Text(s.text),
                          ),
                      ],
                    ),
            ),
            scale: scale,
          ),
        );
        await tester.pumpAndSettle();
        final avatars = find.byKey(const ValueKey('avatar'));
        expect(avatars, findsNWidgets(2));
        for (final e in avatars.evaluate()) {
          final rect = tester.getRect(find.byElementPredicate((v) => v == e));
          expect(rect.width, lessThanOrEqualTo(125));
          expect(rect.right, lessThanOrEqualTo(width));
        }
        if (width >= 320 && scale == 1) {
          expect(
            tester.getTopLeft(avatars.first).dy,
            tester.getTopLeft(avatars.last).dy,
          );
        }
        await tester.tap(find.text('补充帖子'));
        expect(target, contains('tid=203'));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('ordinary table scrolls horizontally and places merged cells', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final table = parse(
      '<table><tr><td rowspan="2">甲</td><td colspan="2">乙</td><td>丙</td></tr><tr><td>丁</td><td>戊</td><td>己</td></tr></table>',
    ).single.table!;
    await tester.pumpWidget(
      shell(
        ForumMediaTable(
          table: table,
          builder: (b) => Text(b.spans.map((s) => s.text).join()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('丁')).dx,
      tester.getTopLeft(find.text('乙')).dx,
    );
    expect(
      tester.getTopLeft(find.text('丁')).dy,
      greaterThan(tester.getTopLeft(find.text('乙')).dy),
    );
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('丙')).dx, lessThan(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reader retains table images, link navigation and legacy leaf anchors',
    (tester) async {
      final site = ForumFixtureSite()
        ..threadMarkup = threadFixture(next: false)
            .replaceFirst('<p>虚构首楼正文 <b>重点内容</b></p>', indexMarkup);
      addTearDown(site.transport.close);
      final store = MemoryStore();
      // An old flattened index points to the second image inside the new table.
      await store.writeRecord(
        'forum-reading/javbus:post:101',
        jsonEncode({
          'pid': '201',
          'block': 3,
          'offset': 0,
          'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
        }),
      );
      await mount(tester, site, store, const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final source = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      expect(source.keys['201:3']?.currentContext, isNotNull);
      expect(source.scroll.offset, greaterThan(0));
      final image = find
          .descendant(
            of: find.byType(ForumMediaTable),
            matching: find.byType(ForumImageView),
          )
          .first;
      await tester.ensureVisible(image);
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(of: image, matching: find.byType(InkWell)).first,
      );
      await tester.pumpAndSettle();
      final gallery = tester.widget<ForumImageGallery>(
        find.byType(ForumImageGallery),
      );
      expect(
        gallery.images.map((i) => i.url),
        containsAll([
          'https://images.example.test/one.png',
          'https://images.example.test/two.png',
        ]),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('补充帖子'));
      await tester.pumpAndSettle();
      final before = source.scroll.offset;
      await tester.tapAt(
        tester.getTopLeft(find.text('补充帖子')) + const Offset(10, 18),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<RemotePostReader>(find.byType(RemotePostReader)).id,
        'javbus:post:203',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(source.scroll.offset, closeTo(before, 1));
      await source.saveReadingPosition();
      final saved = jsonDecode(
        (await store.records(
          'forum-reading/',
        ))['forum-reading/javbus:post:101']!,
      );
      expect(saved['block'], isNonNegative);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nested and comment index tables never reuse body anchor keys', (
    tester,
  ) async {
    final nested =
        '<table><tr><td>A</td><td>B</td><td>$indexMarkup</td></tr></table><p>嵌套之后</p>';
    final site = ForumFixtureSite()
      ..threadMarkup = threadFixture(next: false)
          .replaceFirst('<p>虚构首楼正文 <b>重点内容</b></p>', nested)
          .replaceFirst('虚构点评 1', indexMarkup);
    addTearDown(site.transport.close);
    await mount(tester, site, MemoryStore(), const Size(412, 1800));
    await tester.tap(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    final reader = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    for (var i = 0; i < 5; i++) {
      reader.scroll.jumpTo(
        (reader.scroll.offset + 500).clamp(
          0,
          reader.scroll.position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(
      reader.reader.floors.first.comments.first.content.any(
        (b) => b.table != null,
      ),
      isTrue,
    );
  });

  testWidgets('known image dimensions reserve the final scaled height', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    final bytes = await tester.runAsync(() => bitmap(750, 500));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          forumImageProvider.overrideWith((ref, key) => pending.future),
        ],
        child: shell(
          SingleChildScrollView(
            child: SizedBox(
              width: 320,
              child: ForumImageView(
                image: const ForumImage(
                  'https://images.example.test/known.png',
                  width: 750,
                  height: 500,
                ),
                referer: 'https://www.javbus.com/',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final before = tester.getSize(find.byType(ForumImageView));
    expect(before.height, closeTo(320 / 1.5, .001));
    pending.complete(bytes);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(tester.getSize(find.byType(ForumImageView)), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed cover previews still fill their cell', (tester) async {
    final bytes = await tester.runAsync(() => bitmap(125, 125));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          forumImageProvider.overrideWith((ref, key) async => bytes!),
        ],
        child: shell(
          const SizedBox(
            width: 170,
            height: 136,
            child: ForumImageView(
              image: ForumImage('https://images.example.test/cover.png'),
              referer: 'https://www.javbus.com/',
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final raster = tester.renderObject<RenderImage>(find.byType(RawImage));
    expect(raster.size, const Size(170, 136));
    expect(raster.fit, BoxFit.cover);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(125, 125), const Size(200, 4000)]) {
    testWidgets(
      'body uses encoded size without upscaling or a fixed aspect box: $size',
      (tester) async {
        final bytes = await tester.runAsync(
          () => bitmap(size.width.toInt(), size.height.toInt()),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              forumImageProvider.overrideWith((ref, key) async => bytes!),
            ],
            child: shell(
              SingleChildScrollView(
                child: SizedBox(
                  width: 320,
                  child: ForumImageView(
                    image: const ForumImage(
                      'https://images.example.test/test.png',
                    ),
                    referer: 'https://www.javbus.com/',
                  ),
                ),
              ),
            ),
          ),
        );
        for (var i = 0; i < 15; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        final image = find.byType(Image);
        expect(image, findsOneWidget);
        final rect = tester.getSize(image);
        expect(rect.width, size.width);
        expect(rect.height, size.height);
        final raster = tester.renderObject<RenderImage>(find.byType(RawImage));
        final fitted = applyBoxFit(
          raster.fit!,
          Size(raster.image!.width.toDouble(), raster.image!.height.toDouble()),
          raster.size,
        );
        expect(fitted.destination, raster.size);
        if (size.height > 1920) {
          expect(raster.image!.height, lessThanOrEqualTo(1920));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
