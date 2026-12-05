import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/profile/profile_repository.dart';

final imageRetentionProvider = Provider((ref) {
  ref.watch(
    profileProvider.select(
      (value) => (value.asData?.value.owner, value.asData?.value.sessionValid),
    ),
  );
  final cache = ImageRetention();
  ref.onDispose(cache.clear);
  return cache;
});

/// Retain recent compressed images, independently of the decoded bitmap cache.
class ImageRetention {
  ImageRetention({this.maxBytes = 16 * 1024 * 1024, this.maxEntries = 64});
  final int maxBytes, maxEntries;
  final _items = <Object, ({int bytes, VoidCallback release})>{};
  int bytes = 0;

  void retain(Object key, int size, VoidCallback release) {
    forget(key);
    _items[key] = (bytes: size, release: release);
    bytes += size;
    while (bytes > maxBytes || _items.length > maxEntries) {
      final oldest = _items.entries.first;
      forget(oldest.key);
      oldest.value.release();
    }
  }

  void touch(Object key) {
    final value = _items.remove(key);
    if (value != null) _items[key] = value;
  }

  void forget(Object key) {
    bytes -= _items.remove(key)?.bytes ?? 0;
  }

  void clear() {
    final old = _items.values.toList();
    _items.clear();
    bytes = 0;
    for (final item in old) {
      item.release();
    }
  }
}
