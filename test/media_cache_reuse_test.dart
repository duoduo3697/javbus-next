import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/catalog_image.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/image_retention.dart';
import 'package:jnext/shared/widgets/cached_bytes_image.dart';
import 'package:jnext/shared/widgets/image_decode.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/features/profile/profile_repository.dart';

import 'image_decode_test.dart' show png;
import 'movie_images_test.dart' show themed;

void main() {
  testWidgets(
    'warm decoded cover survives byte eviction and a different referer; another movie never inherits its frame',
    (tester) async {
      final bytes = (await tester.runAsync(() => png(32, 40)))!;
      var loads = 0;
      final pending = Completer<Uint8List>();
      final container = ProviderContainer(
        overrides: [
          catalogMediaLoaderProvider.overrideWithValue((uri, _) {
            loads++;
            return uri.path == '/b' ? pending.future : Future.value(bytes);
          }),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(() => PaintingBinding.instance.imageCache.clear());
      Future<void> mount(String url, String referer) => tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: themed(
            SizedBox(
              width: 140,
              height: 175,
              child: CatalogImage(url: url, referer: referer),
            ),
          ),
        ),
      );
      await container.read(profileProvider.future);
      final scope = container.read(imageRetentionProvider);
      final decoded = boundedImage(
        CachedBytesImage(
          identity: (publicImageKey('https://images.example.test/a'), 0),
          scope: scope,
          load: () async {
            loads++;
            return bytes;
          },
        ),
        640,
      );
      await tester.runAsync(() async {
        final ready = Completer<void>();
        final stream = decoded.resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener((info, _) {
          info.dispose();
          if (!ready.isCompleted) ready.complete();
        }, onError: ready.completeError);
        stream.addListener(listener);
        await ready.future;
        stream.removeListener(listener);
      });
      await mount('https://images.example.test/a', 'https://example.test/list');
      expect(
        tester.renderObject<RenderImage>(find.byType(RawImage)).image,
        isNotNull,
      );
      final initialLoads = loads;
      await tester.pumpWidget(const SizedBox.shrink());
      container.invalidate(
        catalogImageProvider((
          url: 'https://images.example.test/a',
          referer: 'https://example.test/list',
        )),
      );
      await container.pump();
      await mount(
        'https://images.example.test/a',
        'https://example.test/detail',
      );
      expect(
        tester.renderObject<RenderImage>(find.byType(RawImage)).image,
        isNotNull,
      );
      expect(
        loads,
        initialLoads,
        reason: 'warm bitmap needs neither disk read nor bytes provider',
      );
      await mount(
        'https://images.example.test/b',
        'https://example.test/detail',
      );
      expect(
        tester.renderObject<RenderImage>(find.byType(RawImage)).image,
        isNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      pending.complete(bytes);
      await tester.pumpAndSettle();
    },
  );
}
