import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_image_status.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';

// Synthetic payload exercises the existing non-security fingerprint without
// retaining a third-party bitmap. The actual public notice is checked separately.
Uint8List removalFingerprintFixture() =>
    Uint8List.fromList([...List.filled(498, 0), 1, 142, 177, 252, 83]);
const removedUrl = 'https://i.imgur.com/fictional-removed.png';
const referer = 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101';
Uint8List normalImage() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
);

class NoImageExport extends PlatformActions {
  int calls = 0;
  @override
  Future<void> saveImage(Uint8List bytes) async {
    calls++;
  }
}

void main() {
  test('only verified host and full fingerprint identify a removal notice', () {
    final bytes = removalFingerprintFixture();
    expect(isRemovedForumImage(removedUrl, bytes), isTrue);
    expect(
      isRemovedForumImage('https://forum.javcdn.cc/fictional.png', bytes),
      isTrue,
    );
    expect(
      isRemovedForumImage('https://images.example.test/fictional.png', bytes),
      isFalse,
    );
    expect(isRemovedForumImage(removedUrl, Uint8List(503)), isFalse);
    expect(isRemovedForumImage(removedUrl, normalImage()), isFalse);
  });
  test(
    'repository rejects known placeholder before opening its file directory',
    () async {
      var directoryCalls = 0;
      final repo = SavedImagesRepository(MemoryStore(), () async {
        directoryCalls++;
        return Directory.systemTemp;
      });
      await expectLater(
        repo.add(
          'alice',
          const ImagePostSource(
            id: 'javbus:post:101',
            title: '虚构主题',
            author: '虚构作者',
          ),
          removedUrl,
          removalFingerprintFixture(),
        ),
        throwsA(isA<RemovedForumImage>()),
      );
      expect(directoryCalls, 0);
      expect(await repo.list('alice'), isEmpty);
    },
  );
  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'known notice collapses in body and recheck can recover at $size dark=$dark',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          tester.platformDispatcher.textScaleFactorTestValue = 1.6;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          var removed = true, reads = 0;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                forumMediaLoaderProvider.overrideWithValue((_, _, _) async {
                  reads++;
                  return removed ? removalFingerprintFixture() : normalImage();
                }),
              ],
              child: FTheme(
                data: dark ? AppTheme.dark : AppTheme.light,
                child: const MaterialApp(
                  home: Scaffold(
                    body: SingleChildScrollView(
                      child: Column(
                        children: [
                          ForumImageView(
                            image: ForumImage(removedUrl, aspectRatio: .5),
                            referer: referer,
                          ),
                          Text('后续正文'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('原图已失效 · 重新检查'), findsOneWidget);
          expect(
            tester.getSize(find.byType(ForumImageView)).height,
            lessThan(100),
          );
          expect(find.text('后续正文'), findsOneWidget);
          removed = false;
          await tester.tap(find.byTooltip('重新检查原图'));
          await tester.pumpAndSettle();
          expect(reads, 2);
          expect(find.text('原图已失效 · 重新检查'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets(
    'removed image cannot be exported or collected even through gallery actions',
    (tester) async {
      final platform = NoImageExport(), store = MemoryStore();
      var sourceReads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            platformActionsProvider.overrideWithValue(platform),
            forumMediaLoaderProvider.overrideWithValue(
              (_, _, _) async => removalFingerprintFixture(),
            ),
          ],
          child: FTheme(
            data: AppTheme.light,
            child: MaterialApp(
              home: ForumImageGallery(
                images: const [ForumImage(removedUrl)],
                referer: referer,
                owner: 'javbus:guest',
                initialIndex: 0,
                postId: 'javbus:post:101',
                postSource: () async {
                  sourceReads++;
                  return const ImagePostSource(
                    id: 'javbus:post:101',
                    title: '虚构主题',
                    author: '虚构作者',
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('原图已失效 · 重新检查'), findsOneWidget);
      for (final action in ['保存到相册', '收藏到应用']) {
        await tester.tap(find.byTooltip('图片操作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(find.text('原图已失效，无法保存或收藏'), findsOneWidget);
      }
      expect(platform.calls, 0);
      expect(sourceReads, 0);
      expect(await store.records('saved-images/'), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
