import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';
import 'package:jnext/shared/widgets/zoom_gallery.dart';

import 'forum_image_status_test.dart'
    show normalImage, removalFingerprintFixture, removedUrl, referer;

Widget themed(Widget child) => FTheme(
  data: AppTheme.light,
  child: MaterialApp(home: Scaffold(body: child)),
);

void main() {
  for (final forum in [true, false]) {
    testWidgets(
      'preview $forum only dismisses a long single downward swipe at original scale',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              forumMediaLoaderProvider.overrideWithValue(
                (_, _, _) async => normalImage(),
              ),
            ],
            child: themed(
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    ImagePreviewRoute(
                      builder: (_) => forum
                          ? const ForumImageGallery(
                              images: [
                                ForumImage(removedUrl),
                                ForumImage('https://i.imgur.com/other.png'),
                              ],
                              referer: referer,
                              owner: 'javbus:guest',
                              initialIndex: 0,
                            )
                          : ZoomGallery(
                              initialIndex: 0,
                              count: 2,
                              builder: (_, i) => Text('image $i'),
                            ),
                    ),
                  ),
                  child: const Text('查看'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('查看'));
        await tester.pumpAndSettle();
        final viewer = find.byType(InteractiveViewer);
        final center = tester.getCenter(viewer.first);
        Future<void> drag(Offset d) async {
          await tester.dragFrom(center, d);
          await tester.pumpAndSettle();
        }

        await drag(const Offset(-160, 0));
        expect(find.text('2 / 2'), findsOneWidget);
        await drag(const Offset(160, 0));
        expect(find.text('1 / 2'), findsOneWidget);
        for (final d in [
          const Offset(0, 40),
          const Offset(0, -180),
          const Offset(130, 140),
        ]) {
          await drag(d);
          expect(tester.getCenter(viewer.first), center);
        }
        final finger = await tester.startGesture(center);
        await finger.moveBy(const Offset(0, 80));
        await tester.pumpAndSettle();
        expect(tester.getCenter(viewer.first).dy, greaterThan(center.dy));
        final second = await tester.startGesture(center + const Offset(50, 0));
        await second.up();
        await finger.moveBy(const Offset(0, 100));
        await finger.up();
        await tester.pumpAndSettle();
        expect(viewer, findsOneWidget);
        Future<void> twice() async {
          await tester.tapAt(center);
          await tester.pump(const Duration(milliseconds: 70));
          await tester.tapAt(center);
          await tester.pumpAndSettle();
        }

        await twice();
        await drag(const Offset(0, 170));
        expect(viewer, findsOneWidget);
        await twice();
        await drag(const Offset(0, 170));
        expect(viewer, findsNothing);
      },
    );
  }
  testWidgets(
    'pinch wins even after first finger moves; zoomed dragging cannot flip; double tap restores paging',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            forumMediaLoaderProvider.overrideWithValue(
              (_, _, _) async => normalImage(),
            ),
          ],
          child: themed(
            const ForumImageGallery(
              images: [
                ForumImage(removedUrl),
                ForumImage('https://i.imgur.com/other.png'),
              ],
              referer: referer,
              owner: 'javbus:guest',
              initialIndex: 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box = tester.getRect(find.byType(InteractiveViewer).first);
      final center = box.center;
      final first = await tester.startGesture(
        center - const Offset(50, 0),
        pointer: 1,
      );
      await first.moveBy(const Offset(-80, 0));
      await tester.pump(const Duration(milliseconds: 30));
      final second = await tester.startGesture(
        center + const Offset(50, 0),
        pointer: 2,
      );
      for (var i = 0; i < 5; i++) {
        await first.moveBy(const Offset(-15, 0));
        await second.moveBy(const Offset(15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer).first,
      );
      expect(
        viewer.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(1.1),
      );
      await tester.dragFrom(center, const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 70));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(
        viewer.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1, .01),
      );
      await tester.timedDragFrom(
        center,
        const Offset(-180, 0),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.dragFrom(center, const Offset(180, 0));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'body and signature show a busy retry and the actual repeated failure',
    (tester) async {
      var calls = 0;
      final pending = <Completer<Uint8List>>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            forumMediaLoaderProvider.overrideWithValue((_, _, _) async {
              calls++;
              if (calls == 1) return removalFingerprintFixture();
              final result = Completer<Uint8List>();
              pending.add(result);
              return result.future;
            }),
          ],
          child: themed(
            const Column(
              children: [
                ForumImageView(image: ForumImage(removedUrl), referer: referer),
                ForumImageView(
                  image: ForumImage(removedUrl),
                  referer: referer,
                  signature: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('原图已失效 · 重新检查'));
      await tester.pump();
      expect(find.text('正在检查…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(calls, 2);
      await tester.tap(find.text('正在检查…'));
      await tester.pump();
      expect(calls, 2);
      pending.last.complete(removalFingerprintFixture());
      await tester.pumpAndSettle();
      expect(find.text('原图仍已失效 · 再次检查'), findsOneWidget);
      await tester.tap(find.text('签名图片已失效 · 重新检查'));
      await tester.pump();
      expect(find.text('正在检查…'), findsOneWidget);
      pending.last.completeError(Exception('offline'));
      await tester.pumpAndSettle();
      expect(find.text('加载失败 · 点击重试'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'condition strip scrolls independently with reset fixed to the right at large font',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final tabs = TabController(length: 2, vsync: const TestVSync());
      addTearDown(tabs.dispose);
      var reset = 0;
      await tester.pumpWidget(
        themed(
          TabBarView(
            controller: tabs,
            children: [
              Column(
                children: [
                  FilterSummary(
                    conditions: [
                      for (final label in [
                        '动漫游戏',
                        '回复最多',
                        '近三个月',
                        '仅看精华',
                        '投票',
                      ])
                        (label: label, onPressed: () {}),
                    ],
                    onReset: () => reset++,
                  ),
                ],
              ),
              const Text('另一页'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = tester.getRect(find.text('重置'));
      await tester.dragFrom(const Offset(190, 30), const Offset(-900, 0));
      await tester.pumpAndSettle();
      expect(tabs.index, 0);
      expect(tester.getRect(find.text('重置')), before);
      expect(find.text('投票').hitTestable(), findsOneWidget);
      await tester.tap(find.text('重置'));
      expect(reset, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
