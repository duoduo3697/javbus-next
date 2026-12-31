import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

typedef CachedBytesImageKey = ({Object imageIdentity, Object scope});

/// Resolve a warm decoded bitmap synchronously, before reading encoded bytes.
/// The scope changes on account/session changes and explicit cache clearing.
class CachedBytesImage extends ImageProvider<CachedBytesImageKey> {
  const CachedBytesImage({
    required this.identity,
    required this.scope,
    required this.load,
  });
  final Object identity, scope;
  final Future<Uint8List> Function() load;

  // Cache the identity alone. The loader can capture a widget, its provider
  // container or the entire encoded image long after the widget is gone.
  CachedBytesImageKey get _key => (imageIdentity: identity, scope: scope);
  bool get isCached => PaintingBinding.instance.imageCache.containsKey(_key);

  @override
  Future<CachedBytesImageKey> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(_key);

  @override
  ImageStreamCompleter loadImage(
    CachedBytesImageKey key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _decode(decode), scale: 1);

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async =>
      decode(await ui.ImmutableBuffer.fromUint8List(await load()));

  @override
  bool operator ==(Object other) =>
      other is CachedBytesImage &&
      other.identity == identity &&
      other.scope == scope;
  @override
  int get hashCode => Object.hash(identity, scope);
}
