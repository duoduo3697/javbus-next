import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/library/javbus_client.dart';
import 'image_retention.dart';

typedef CatalogMediaLoader = Future<Uint8List> Function(Uri uri, Uri referer);
final catalogMediaLoaderProvider = Provider<CatalogMediaLoader>((ref) {
  // Public catalog images never use the signed-in account's transport.
  final client = JavbusClient();
  ref.onDispose(client.close);
  return (uri, referer) => client.media(uri, referer: referer);
});

final catalogImageProvider = FutureProvider.autoDispose
    .family<Uint8List, ({String url, String referer})>((ref, key) async {
      final cache = ref.watch(imageRetentionProvider);
      final bytes = await ref.read(catalogMediaLoaderProvider)(
        Uri.parse(key.url),
        Uri.parse(key.referer),
      );
      if (ref.mounted) {
        final link = ref.keepAlive();
        cache.retain(key, bytes.lengthInBytes, link.close);
        ref.onCancel(() => cache.touch(key));
        ref.onResume(() => cache.touch(key));
        ref.onDispose(() => cache.forget(key));
      }
      return bytes;
    }, retry: (_, _) => null);
