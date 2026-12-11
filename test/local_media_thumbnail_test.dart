import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/shared/data/disk_cache.dart';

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
