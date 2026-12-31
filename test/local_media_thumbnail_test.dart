import 'dart:async';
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

class _DelayedThumbnails extends LocalMediaPlatform {
  final pending = <String, Completer<Uint8List?>>{};

  @override
  Future<Uint8List?> thumbnail(LocalVideo video) =>
      (pending[video.file] = Completer<Uint8List?>()).future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a failed thumbnail releases its slot to the next active file',
    () async {
      final platform = _DelayedThumbnails();
      final container = ProviderContainer(
        overrides: [localMediaPlatformProvider.overrideWithValue(platform)],
      );
      addTearDown(container.dispose);
      final sources = [
        for (final file in ['a', 'b', 'c', 'd'])
          localVideoThumbnailProvider(
            LocalVideo.fromJson({...video.toJson(), 'file': file}),
          ),
      ];
      final listeners = [
        for (final source in sources) container.listen(source, (_, _) {}),
      ];
      await container.pump();
      expect(platform.pending.keys, ['a', 'b']);
      listeners[2].close();
      await container.pump();
      platform.pending['a']!.completeError(StateError('unreadable'));
      expect(await container.read(sources.first.future), isNull);
      expect(platform.pending.keys, ['a', 'b', 'd']);
      platform.pending['d']!.complete(Uint8List.fromList([4]));
      platform.pending['b']!.complete(Uint8List.fromList([2]));
      expect(await container.read(sources.last.future), [4]);
      expect(await container.read(sources[1].future), [2]);
    },
  );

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
