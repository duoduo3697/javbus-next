import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderImage;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/widgets/cached_bytes_image.dart';
import 'package:jnext/shared/widgets/image_decode.dart';
import 'package:jnext/shared/widgets/image_retention.dart';

Future<Uint8List> png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xff8a8a8a), BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Future<Size> decodedSize(ImageProvider provider) async {
  final result = Completer<ImageInfo>();
  final stream = provider.resolve(ImageConfiguration.empty);
  final listener = ImageStreamListener(
    (info, _) => result.complete(info),
    onError: result.completeError,
  );
  stream.addListener(listener);
  final info = await result.future;
  final size = Size(info.image.width.toDouble(), info.image.height.toDouble());
  stream.removeListener(listener);
  info.dispose();
  await provider.evict();
  return size;
}

void main() {
  test('phone and dense tablet previews get bounded reusable pixel sizes', () {
    expect(imageDecodeWidth(320, 1), 320);
    expect(imageDecodeWidth(334, 2.625, maxWidth: 1280), 960);
    expect(imageDecodeWidth(335, 2.625, maxWidth: 1280), 960);
    expect(imageDecodeWidth(390, 3), 1280);
    expect(imageDecodeWidth(680, 2.625), 1600);
    expect(imageDecodeWidth(1400, 4), 1600);
    expect(imageDecodeWidth(680, 2.625, maxWidth: 1440), 1440);
  });

  testWidgets(
    'decode bounds preserve detail, tall-image memory and aspect ratio',
    (tester) async {
      await tester.runAsync(() async {
        final landscape = MemoryImage(await png(2000, 1000));
        expect(
          await decodedSize(boundedImage(landscape, 960)),
          const Size(960, 480),
        );
        final tall = MemoryImage(await png(1000, 6000));
        expect(
          await decodedSize(boundedImage(tall, 1600)),
          const Size(320, 1920),
        );
        final small = MemoryImage(await png(64, 32));
        expect(
          await decodedSize(boundedImage(tall, 1920, maxHeight: null)),
          const Size(1000, 6000),
        );
        expect(
          await decodedSize(boundedImage(small, 1600)),
          const Size(64, 32),
        );
      });
    },
  );

  testWidgets('an old viewer cannot evict its pending replacement', (
    tester,
  ) async {
    final response = Completer<Uint8List>();
    final source = CachedBytesImage(
      identity: 'test-retry',
      scope: Object(),
      load: () => response.future,
    );
    final image = boundedImage(source, 1920, maxHeight: null);
    final cache = PaintingBinding.instance.imageCache;
    final key = await image.obtainKey(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) => info.dispose());
    final old = image.resolve(ImageConfiguration.empty)..addListener(listener);
    await image.evict();
    final replacement = image.resolve(ImageConfiguration.empty)
      ..addListener(listener);
    old.removeListener(listener);
    expect(cache.statusForKey(key).pending, isTrue);
    replacement.removeListener(listener);
    response.complete((await tester.runAsync(() => png(40, 80)))!);
    await tester.pump();
    for (var i = 0; i < 100 && cache.statusForKey(key).pending; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(cache.statusForKey(key).untracked, isTrue);
  });

  Future<List<RenderImage>> renderPhotos(
    WidgetTester tester,
    Uint8List bytes,
    List<Widget> children,
  ) async {
    tester.view.physicalSize = const Size(1800, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final urls = <Uri>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          forumMediaLoaderProvider.overrideWithValue((uri, _, _) async {
            urls.add(uri);
            return Uint8List.fromList(bytes);
          }),
          imageRetentionProvider.overrideWithValue(ImageRetention(maxBytes: 0)),
        ],
        child: MaterialApp(
          theme: AppTheme.material(AppTheme.light),
          home: FTheme(
            data: AppTheme.light,
            child: Center(
              child: SizedBox(width: 500, child: Column(children: children)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final frames = tester
        .renderObjectList<RenderImage>(find.byType(RawImage))
        .toList();
    expect(frames, hasLength(children.length));
    for (
      var i = 0;
      i < 100 && frames.any((frame) => frame.image == null);
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(frames.map((frame) => frame.image), everyElement(isNotNull));
    expect(urls.toSet(), hasLength(urls.length));
    return frames;
  }

  const referer = 'https://www.javbus.com/forum/thread-123-1-1.html';
  testWidgets(
    'only the last viewer releases the large bitmap while the inline preview stays warm',
    (tester) async {
      final bytes = (await tester.runAsync(() => png(960, 1440)))!;
      const image = ForumImage(
        'https://images.example.test/shared.png',
        width: 120,
        height: 180,
      );
      final readers = ValueNotifier(2);
      addTearDown(readers.dispose);
      final frames = await renderPhotos(tester, bytes, [
        const ForumImageView(image: image, referer: referer),
        for (var i = 0; i < 2; i++)
          ValueListenableBuilder<int>(
            valueListenable: readers,
            builder: (_, count, child) =>
                i < count ? child! : const SizedBox.shrink(),
            child: const SizedBox(
              height: 200,
              child: ForumImageView(image: image, referer: referer, full: true),
            ),
          ),
      ]);
      expect(frames[1].image!.isCloneOf(frames[2].image!), isTrue);
      final cache = PaintingBinding.instance.imageCache;
      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      final preview = await images.first.image.obtainKey(
        ImageConfiguration.empty,
      );
      final full = await images.last.image.obtainKey(ImageConfiguration.empty);
      expect(preview, isNot(full));
      readers.value = 1;
      await tester.pumpAndSettle();
      expect(cache.statusForKey(full).live, isTrue);
      expect(frames[1].image!.width, 960);
      readers.value = 0;
      await tester.pumpAndSettle();
      expect(cache.statusForKey(full).untracked, isTrue);
      expect(cache.statusForKey(preview).keepAlive, isTrue);
      expect(frames.first.image!.width, 640);
    },
  );

  testWidgets('forum decodes small inline photos at their displayed width', (
    tester,
  ) async {
    final source = (await tester.runAsync(() => png(1600, 960)))!;
    const count = 8;
    final frames = await renderPhotos(tester, source, [
      for (var i = 0; i < count; i++)
        ForumImageView(
          image: ForumImage(
            'https://images.example.test/$i.png',
            width: 120,
            height: 72,
          ),
          referer: referer,
        ),
    ]);
    final decoded = frames
        .map((frame) => frame.image!.width * frame.image!.height * 4)
        .reduce((a, b) => a + b);
    expect(
      frames.map((frame) => frame.size),
      everyElement(const Size(120, 72)),
    );
    expect(decoded, count * 640 * 384 * 4);
    expect(frames.map((frame) => frame.image!.width), everyElement(640));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'a tall signature shares bytes with the original but evicts its smaller decode',
    (tester) async {
      final source = (await tester.runAsync(() => png(960, 2880)))!;
      const image = ForumImage('https://images.example.test/tall.png');
      final frames = await renderPhotos(tester, source, const [
        ForumImageView(image: image, referer: referer, signature: true),
        SizedBox(
          height: 400,
          child: ForumImageView(image: image, referer: referer, full: true),
        ),
      ]);
      final signature = frames.first.image!, viewer = frames.last.image!;
      final preview = tester.widget<Image>(find.byType(Image).first).image;
      final key = await preview.obtainKey(ImageConfiguration.empty);
      expect(frames.first.size, const Size(240, 144));
      expect((viewer.width, viewer.height), (960, 2880));
      expect(signature.height, 640);
      expect(signature.width, closeTo(640 / 3, 1));
      expect(PaintingBinding.instance.imageCache.containsKey(key), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(PaintingBinding.instance.imageCache.containsKey(key), isFalse);
    },
  );

  testWidgets(
    'forum uses the full source at tablet density and evicts its decode',
    (tester) async {
      final bytes = await tester.runAsync(() => png(2000, 1000));
      final urls = <Uri>[];
      tester.view.physicalSize = const Size(1800, 1800);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            imageRetentionProvider.overrideWithValue(
              ImageRetention(maxBytes: 0),
            ),
            forumMediaLoaderProvider.overrideWithValue((uri, _, _) async {
              urls.add(uri);
              return bytes!;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            home: FTheme(
              data: AppTheme.light,
              child: const Center(
                child: SizedBox(
                  width: 500,
                  child: ForumImageView(
                    image: ForumImage(
                      'https://images.example.test/full.png',
                      thumbnail: 'https://images.example.test/tiny.png',
                    ),
                    referer: 'https://www.javbus.com/forum/thread-123-1-1.html',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final provider =
          tester.widget<Image>(find.byType(Image)).image as ResizeImage;
      expect(provider.width, 1600);
      expect(provider.height, 1920);
      expect(urls, isNotEmpty);
      expect(urls.map((url) => url.path), everyElement('/full.png'));
      final key = (await tester.runAsync(
        () => provider.obtainKey(ImageConfiguration.empty),
      ))!;
      expect(PaintingBinding.instance.imageCache.containsKey(key), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(PaintingBinding.instance.imageCache.containsKey(key), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
