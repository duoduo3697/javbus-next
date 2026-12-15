import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/widgets/image_retention.dart';

import 'local_media_test.dart' show video;

class ThumbnailFixture extends LocalMediaPlatform {
  int calls = 0;
  bool fail = false;
  @override
  Future<Uint8List?> thumbnail(LocalVideo video) async {
    calls++;
    if (fail) throw StateError('unsupported');
    return Uint8List.fromList([1, 2, 3]);
  }
}

void main() {
  test('recent local thumbnails reuse bytes within the shared bounded memory cache', () async {
    final platform = ThumbnailFixture();
    final retained = ImageRetention(maxBytes: 3, maxEntries: 1);
    final container = ProviderContainer(
      overrides: [
        imageRetentionProvider.overrideWithValue(retained),
        localMediaPlatformProvider.overrideWithValue(platform),
      ],
    );
    addTearDown(container.dispose);
    final source = localVideoThumbnailProvider(video);
    var visible = container.listen(source, (_, _) {});
    final bytes = await container.read(source.future);
    visible.close();
    await container.pump();
    visible = container.listen(source, (_, _) {});
    expect(identical(await container.read(source.future), bytes), true);
    expect(platform.calls, 1);
    visible.close();
    retained.clear();
    await container.pump();
    visible = container.listen(source, (_, _) {});
    await container.read(source.future);
    expect(platform.calls, 2);
    expect(retained.bytes, lessThanOrEqualTo(3));
    visible.close();
  });
  test('derived thumbnails survive restart, invalidate on file change and clear independently', () async {
    final directory = await Directory.systemTemp.createTemp('jnext-thumbnail-');
    addTearDown(() => directory.delete(recursive: true));
    final cache = DiskCache(() async => directory);
    final platform = ThumbnailFixture();
    ProviderContainer open() => ProviderContainer(
      overrides: [
        diskCacheProvider.overrideWithValue(cache),
        localMediaPlatformProvider.overrideWithValue(platform),
      ],
    );
    var container = open();
    container.listen(localVideoThumbnailProvider(video), (_, _) {});
    expect(await container.read(localVideoThumbnailProvider(video).future), [
      1,
      2,
      3,
    ]);
    container.dispose();
    container = open();
    container.listen(localVideoThumbnailProvider(video), (_, _) {});
    expect(await container.read(localVideoThumbnailProvider(video).future), [
      1,
      2,
      3,
    ]);
    expect(platform.calls, 1);
    final changed = LocalVideo.fromJson({...video.toJson(), 'modified': 42});
    container.listen(localVideoThumbnailProvider(changed), (_, _) {});
    expect(await container.read(localVideoThumbnailProvider(changed).future), [
      1,
      2,
      3,
    ]);
    expect(platform.calls, 2);
    container.dispose();
    await cache.clear();
    container = open();
    container.listen(localVideoThumbnailProvider(video), (_, _) {});
    expect(await container.read(localVideoThumbnailProvider(video).future), [
      1,
      2,
      3,
    ]);
    expect(platform.calls, 3);
    container.dispose();
  });
  test('unreadable and unsupported files keep a usable fallback', () async {
    final platform = ThumbnailFixture()..fail = true;
    final container = ProviderContainer(
      overrides: [localMediaPlatformProvider.overrideWithValue(platform)],
    );
    addTearDown(container.dispose);
    expect(
      await container.read(localVideoThumbnailProvider(video).future),
      isNull,
    );
    expect(
      await container.read(
        localVideoThumbnailProvider(video.copy(available: false)).future,
      ),
      isNull,
    );
    expect(platform.calls, 1);
    final legacy = {...video.toJson()}..remove('modified');
    expect(LocalVideo.fromJson(legacy).modified, 0);
  });
}
