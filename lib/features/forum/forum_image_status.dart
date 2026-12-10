import 'dart:typed_data';

import '../../shared/data/catalog.dart';

class RemovedForumImage extends CatalogFailure {
  const RemovedForumImage() : super('原图已失效，无法保存或收藏');
}

// Exact fingerprint of Imgur's verified 503-byte removal notice. Never infer
// removal from dimensions, size alone, an HTTP success, or image decode errors.
bool isRemovedForumImage(String url, Uint8List bytes) {
  if (bytes.length != 503 ||
      !const {
        'forum.javcdn.cc',
        'i.imgur.com',
      }.contains(Uri.tryParse(url)?.host)) {
    return false;
  }
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return hash == 808841344;
}
