import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/features/profile/saved_images_page.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';

Uint8List animatedGif() => Uint8List.fromList([
  ...ascii.encode('GIF89a'),
  1,
  0,
  1,
  0,
  128,
  0,
  0,
  0,
  0,
  0,
  255,
  255,
  255,
  for (final code in [68, 76]) ...[
    33,
    249,
    4,
    0,
    20,
    0,
    0,
    0,
    44,
    0,
    0,
    0,
    0,
    1,
    0,
    1,
    0,
    0,
    2,
    2,
    code,
    1,
    0,
  ],
  59,
]);
const source = ImagePostSource(
  id: 'javbus:post:101',
  title: '虚构图片主题',
  author: '虚构作者',
  published: '2026-12-01 10:00',
);

class ImagePlatform extends PlatformActions {
  Uint8List? saved;
  @override
  Future<void> saveImage(Uint8List bytes) async {
    saved = bytes;
  }
}

class FailingImageStore extends MemoryStore {
  bool fail = true;
  @override
  Future<void> writeRecord(String key, String? data) async {
    if (fail) throw StateError('Storage unavailable');
    await super.writeRecord(key, data);
  }
}

void main() {
  test(
    'a whole preview group resolves the private directory only once',
    () async {
      var calls = 0;
      final repo = SavedImagesRepository(MemoryStore(), () async {
        calls++;
        return Directory('/fixture');
      });
      final images = List.generate(
        100,
        (i) => SavedPostImage(
          file: '$i.gif',
          url: 'image/$i',
          post: const ImagePostSource(id: 'p', title: '', author: ''),
          collected: DateTime(2026),
        ),
      );
      final files = await repo.files('user-a', images);
      expect(calls, 1);
      expect(
        files.map((f) => f.uri.pathSegments.last),
        images.map((i) => i.file),
      );
      expect(
        (await repo.file('user-b', images.first)).path,
        isNot(files.first.path),
      );
    },
  );

  testWidgets(
    'collecting from a post writes the original and appears offline in its post group',
    (tester) async {
      late Directory dir;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('jnext-collection-flow-');
      });
      addTearDown(() => dir.delete(recursive: true));
      final store = MemoryStore(),
          repo = SavedImagesRepository(MemoryStore(), () async => dir);
      final container = ProviderContainer(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          savedImagesRepositoryProvider.overrideWithValue(repo),
          forumMediaLoaderProvider.overrideWithValue(
            (_, _, _) async => animatedGif(),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: FTheme(
            data: AppTheme.light,
            child: MaterialApp(
              home: ForumImageGallery(
                images: const [ForumImage('https://images.test/animated.gif')],
                referer: 'https://www.javbus.com/forum/forum.php',
                owner: 'javbus:guest',
                initialIndex: 0,
                postId: source.id,
                postSource: () async => source,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('图片操作'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('收藏到应用'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        });
        await tester.pump(const Duration(milliseconds: 20));
        if ((await tester.runAsync(() => repo.list('javbus:guest')))!
            .isNotEmpty) {
          break;
        }
      }
      await tester.runAsync(() async {
        final image = (await repo.list('javbus:guest')).single;
        expect(
          await (await repo.file('javbus:guest', image)).readAsBytes(),
          animatedGif(),
        );
      });
      expect(find.text('已收藏到应用'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      container.invalidate(forumMediaLoaderProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: FTheme(
            data: AppTheme.light,
            child: const MaterialApp(home: Scaffold(body: SavedImagesPage())),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      expect(find.text(source.title), findsOneWidget);
      expect(find.text(source.author), findsNothing);
      await tester.tap(find.byTooltip('图片操作'));
      await tester.pumpAndSettle();
      expect(find.textContaining(source.author), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('图片操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('多选图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold).last))
          .clearSnackBars();
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出收藏'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除').last);
      await tester.pump(const Duration(milliseconds: 300));
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        });
        await tester.pump(const Duration(milliseconds: 20));
        if ((await tester.runAsync(() => repo.list('javbus:guest')))!.isEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      expect(await tester.runAsync(() => repo.list('javbus:guest')), isEmpty);
      await tester.pumpAndSettle();
      expect(find.text('已选 0 项'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  test('original GIF bytes survive persistence, duplicate calls and owner separation', () async {
    final dir = await Directory.systemTemp.createTemp('jnext-images-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = MemoryStore(), bytes = animatedGif();
    final codec = await ui.instantiateImageCodec(bytes);
    expect(codec.frameCount, 2);
    codec.dispose();
    final repo = SavedImagesRepository(store, () async => dir);
    final images = await Future.wait([
      repo.add('alice', source, 'https://images.test/a.gif', bytes),
      repo.add('alice', source, 'https://images.test/a.gif', bytes),
    ]);
    expect(images[0].file, images[1].file);
    expect(await (await repo.file('alice', images[0])).readAsBytes(), bytes);
    expect(await repo.list('bob'), isEmpty);
    final bob = await repo.add(
      'bob',
      source,
      'https://images.test/a.gif',
      bytes,
    );
    await repo.remove('alice', images[0]);
    expect(await repo.list('alice'), isEmpty);
    expect(await (await repo.file('bob', bob)).exists(), isTrue);
    final reopened = SavedImagesRepository(store, () async => dir);
    expect((await reopened.list('bob')).single.post.author, '虚构作者');
    expect(await (await reopened.file('bob', bob)).readAsBytes(), bytes);
  });
  test('failed record writes leave no false favorite or file; deletion failure restores file', () async {
    final dir = await Directory.systemTemp.createTemp('jnext-images-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = FailingImageStore(),
        repo = SavedImagesRepository(store, () async => dir);
    await expectLater(
      repo.add('alice', source, 'https://images.test/a.gif', animatedGif()),
      throwsStateError,
    );
    expect(await repo.list('alice'), isEmpty);
    expect(
      await dir.list(recursive: true).where((e) => e is File).toList(),
      isEmpty,
    );
    store.fail = false;
    final image = await repo.add(
      'alice',
      source,
      'https://images.test/a.gif',
      animatedGif(),
    );
    store.fail = true;
    await expectLater(repo.remove('alice', image), throwsStateError);
    expect((await repo.list('alice')).length, 1);
    expect(
      await (await repo.file('alice', image)).readAsBytes(),
      animatedGif(),
    );
    expect(
      () => originalImageExtension(
        Uint8List.fromList(ascii.encode('<html>error</html>')),
      ),
      throwsFormatException,
    );
    expect(
      () => SavedPostImage.fromJson({'file': '../../escape.gif'}),
      throwsFormatException,
    );
  });
  testWidgets('gallery exports exact animated bytes without PNG conversion', (
    tester,
  ) async {
    final platform = ImagePlatform(), store = MemoryStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          platformActionsProvider.overrideWithValue(platform),
          forumMediaLoaderProvider.overrideWithValue(
            (_, _, _) async => animatedGif(),
          ),
        ],
        child: MaterialApp(
          home: FTheme(
            data: AppTheme.light,
            child: const ForumImageGallery(
              images: [ForumImage('https://images.test/a.gif')],
              referer: 'https://www.javbus.com/forum/forum.php',
              owner: 'javbus:guest',
              initialIndex: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byTooltip('图片操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('保存到相册'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(platform.saved, animatedGif());
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'grouped image favorites use local files and omit summary notices at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        late Directory dir;
        late SavedImagesRepository repo;
        await tester.runAsync(() async {
          dir = await Directory.systemTemp.createTemp('jnext-images-widget-');
          repo = SavedImagesRepository(MemoryStore(), () async => dir);
          await repo.add(
            'javbus:guest',
            source,
            'https://images.test/a.gif',
            animatedGif(),
          );
        });
        addTearDown(() => dir.delete(recursive: true));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [savedImagesRepositoryProvider.overrideWithValue(repo)],
            child: MaterialApp(
              home: FTheme(
                data: AppTheme.light,
                child: const Scaffold(body: SavedImagesPage()),
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('虚构图片主题'), findsOneWidget);
        expect(find.text('虚构作者'), findsNothing);
        await tester.tap(find.byTooltip('图片操作'));
        await tester.pumpAndSettle();
        expect(find.textContaining('虚构作者'), findsOneWidget);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(find.textContaining('仅存于'), findsNothing);
        expect(find.textContaining('项媒体'), findsNothing);
        expect(find.text('GIF'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
