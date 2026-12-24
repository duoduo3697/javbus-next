import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/library/javbus_client.dart';
import '../../features/javdb/javdb_images.dart';
import '../data/disk_cache.dart';
import 'image_retention.dart';

typedef CatalogMediaLoader = Future<Uint8List> Function(Uri uri, Uri referer);

final catalogImageSizeProvider = FutureProvider.autoDispose
    .family<ui.Size, ({String url, String referer})>((ref, key) async {
      final bytes = await ref.watch(catalogImageProvider(key).future);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          return ui.Size(
            descriptor.width.toDouble(),
            descriptor.height.toDouble(),
          );
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    }, retry: (_, _) => null);
final catalogMediaLoaderProvider = Provider<CatalogMediaLoader>((ref) {
  // Public catalog images never use the signed-in account's transport.
  final client = JavbusClient();
  ref.onDispose(client.close);
  final supplement = JavdbImages();
  ref.onDispose(supplement.close);
  final cache = ref.watch(diskCacheProvider);
  Future<Uint8List> load(Uri uri, Uri referer) =>
      const {'tp.mllsh.com', 'c0.jdbstatic.com'}.contains(uri.host)
      ? supplement.fetch(uri)
      : client.media(uri, referer: referer);
  return (uri, referer) => cache == null
      ? load(uri, referer)
      : cache.load(
          publicImageKey(uri.toString()),
          () => load(uri, referer),
          waitForDisk: false,
        );
});

final catalogImageProvider = FutureProvider.autoDispose
    .family<Uint8List, ({String url, String referer})>((ref, key) async {
      final pending = ref.keepAlive();
      try {
        protectCacheEntry(
          ref,
          ref.read(diskCacheProvider),
          publicImageKey(key.url),
        );
        final cache = ref.watch(imageRetentionProvider);
        final bytes = await ref.read(catalogMediaLoaderProvider)(
          Uri.parse(key.url),
          Uri.parse(key.referer),
        );
        if (ref.mounted) {
          final link = ref.keepAlive();
          cache.retain(key, bytes.lengthInBytes, link.close);
          ref.onCancel(() {
            if (!cache.touch(key)) {
              scheduleMicrotask(() {
                if (ref.mounted) {
                  cache.retain(key, bytes.lengthInBytes, ref.keepAlive().close);
                }
              });
            }
          });
          ref.onResume(() => cache.touch(key));
          ref.onDispose(() => cache.forget(key));
        }
        return bytes;
      } finally {
        pending.close();
      }
    }, retry: (_, _) => null);
