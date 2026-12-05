import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/shared/data/forum_models.dart';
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
            forumMediaLoaderProvider.overrideWithValue((uri, _) async {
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
