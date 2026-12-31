import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'forum_media_layout_test.dart' show bitmap, shell;
import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'support.dart' show MemoryStore;

import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

void main() {
  testWidgets(
    'a newly sized lower image never flashes an already visible image upward',
    (tester) async {
      final bytes = (await tester.runAsync(() => bitmap(750, 900)))!;
      final delayed = Completer<Uint8List>();
      final markup = List.generate(
        8,
        (i) =>
            '<p>虚构段落$i</p><img src="https://images.example.test/jump-$i.png">',
      ).join();
      final site = ForumFixtureSite()
        ..threadMarkup = threadFixture(next: false)
            .replaceFirst('<p>虚构首楼正文 <b>重点内容</b></p>', markup);
      addTearDown(site.transport.close);
      await mount(
        tester,
        site,
        MemoryStore(),
        const Size(1280, 800),
        media: (uri, _, _) => uri.path.endsWith('jump-1.png')
            ? delayed.future
            : Future.value(bytes),
      );
      await tester.tap(find.byType(PostTile).first);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      final reader = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      reader.scroll.jumpTo(450);
      await tester.pump();
      await tester.pump();
      final original = reader.scroll.offset;
      final offsets = <double>[];
      void record() => offsets.add(reader.scroll.offset);
      reader.scroll.addListener(record);
      delayed.complete(bytes);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      reader.scroll.removeListener(record);
      expect(
        reader.imageSizes.keys,
        contains('https://images.example.test/jump-1.png'),
      );
      expect(
        offsets,
        everyElement(closeTo(original, .5)),
        reason: 'Sizing content below the viewport must not align the current row to its start and then jump back.',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('a recycled image retains its measured height while remounting', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(() => bitmap(750, 900)))!;
    var visible = true;
    Size? measured;
    late StateSetter redraw;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          forumImageProvider.overrideWith((ref, key) async {
            ref.keepAlive();
            return Uint8List.fromList(bytes);
          }),
        ],
        child: shell(
          StatefulBuilder(
            builder: (context, setState) {
              redraw = setState;
              return Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 320,
                  child: visible
                      ? ForumImageView(
                          image: const ForumImage(
                            'https://images.example.test/recycled.png',
                          ),
                          referer: 'https://www.javbus.com/forum/',
                          initialSize: measured,
                          onSize: (size) => measured = size,
                        )
                      : const SizedBox(),
                ),
              );
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final height = tester.getSize(find.byType(ForumImageView)).height;
    expect(height, closeTo(384, .01));
    redraw(() => visible = false);
    await tester.pump();
    await tester.pump();
    redraw(() => visible = true);
    await tester.pump();
    expect(
      tester.getSize(find.byType(ForumImageView)).height,
      closeTo(height, .01),
      reason: 'Re-entering a lazy list must not shrink a loaded image to a placeholder.',
    );
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('reader preserves a body image when its lazy row is recreated', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(() => bitmap(750, 900)))!;
    final markup = List.generate(
      10,
      (i) =>
          '<p>虚构段落$i</p><img src="https://images.example.test/media-$i.png">',
    ).join();
    final site = ForumFixtureSite()
      ..threadMarkup = threadFixture(next: false)
          .replaceFirst('<p>虚构首楼正文 <b>重点内容</b></p>', markup);
    addTearDown(site.transport.close);
    await mount(
      tester,
      site,
      MemoryStore(),
      const Size(1280, 800),
      media: (_, _, _) async => bytes,
    );
    await tester.tap(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final reader = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    final first = find.byWidgetPredicate(
      (w) => w is ForumImageView && w.image.url.endsWith('/media-0.png'),
    );
    final height = tester.getSize(first).height;
    expect(height, greaterThan(96));
    reader.scroll.jumpTo(2500);
    await tester.pump();
    await tester.pump();
    expect(first, findsNothing);
    reader.scroll.jumpTo(0);
    await tester.pump();
    expect(tester.getSize(first).height, closeTo(height, .01));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
