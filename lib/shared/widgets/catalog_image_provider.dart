import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/library/javbus_client.dart';
import '../../features/javdb/javdb_images.dart';
import '../data/disk_cache.dart';
import '../data/image_download_queue.dart';
import 'image_retention.dart';

typedef CatalogMediaLoader = Future<Uint8List> Function(
  Uri uri,
  Uri referer,
  CancelToken cancelToken,
);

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
  final downloads = ref.watch(_catalogDownloadsProvider);
  final cache = ref.watch(diskCacheProvider);
  Future<Uint8List> load(Uri uri, Uri referer, CancelToken token) =>
      downloads.run(
        uri,
        token,
        () => const {'tp.mllsh.com', 'c0.jdbstatic.com'}.contains(uri.host)
            ? supplement.fetch(uri, cancelToken: token)
            : client.media(uri, referer: referer, cancelToken: token),
      );
  return (uri, referer, cancelToken) => cache == null
      ? load(uri, referer, cancelToken)
      : cache.load(
          publicImageKey(uri.toString()),
          (transport) => load(uri, referer, transport),
          waitForDisk: false,
          cancelToken: cancelToken,
        );
});

final _catalogDownloadsProvider = Provider((ref) {
  final downloads = ImageDownloadQueue<Uri>(regularLimit: 8);
  ref.onDispose(downloads.close);
  return downloads;
});

// A viewer can open an image that's already queued by the preview grid.
// Promote that shared read for as long as a detail cover or viewer needs it.
final catalogImagePriorityProvider = Provider.autoDispose.family<void, Uri>((
  ref,
  uri,
) {
  final downloads = ref.watch(_catalogDownloadsProvider);
  ref.onDispose(downloads.prioritize(uri));
});

// Flutter invokes the loader only on a decoded cache miss, and may share its
// pending frame across cards with different referers. Keep that read attached
// to all cards for this URL, without fetching bytes on a warm bitmap hit.
final catalogImageReaderProvider = Provider.autoDispose
    .family<Future<Uint8List> Function(String referer), String>((ref, url) {
      ref.watch(imageRetentionProvider);
      // Different decode sizes can miss together. Only one byte provider
      // should charge the compressed data to the LRU for that shared read.
      Future<Uint8List>? pending;
      Future<Uint8List> read(String referer) async {
        final subscription = ref.listen(
          catalogImageProvider((url: url, referer: referer)).future,
          (_, _) {},
        );
        try {
          return await subscription.read();
        } finally {
          pending = null;
          subscription.close();
        }
      }

      return (referer) => pending ??= read(referer);
    });

final catalogImageProvider = FutureProvider.autoDispose
    .family<Uint8List, ({String url, String referer})>((ref, key) async {
      protectCacheEntry(
        ref,
        ref.read(diskCacheProvider),
        publicImageKey(key.url),
      );
      final cache = ref.watch(imageRetentionProvider);
      final token = CancelToken();
      final unregister = ref.onDispose(token.cancel);
      final Uint8List bytes;
      try {
        bytes = await ref.read(catalogMediaLoaderProvider)(
          Uri.parse(key.url),
          Uri.parse(key.referer),
          token,
        );
      } finally {
        if (ref.mounted) unregister();
      }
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
    }, retry: (_, _) => null);
