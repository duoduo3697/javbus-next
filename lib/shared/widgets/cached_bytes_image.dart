import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Resolve a warm decoded bitmap synchronously, before reading encoded bytes.
/// The scope changes on account/session changes and explicit cache clearing.
class CachedBytesImage extends ImageProvider<CachedBytesImage> {
  const CachedBytesImage({
    required this.identity,
    required this.scope,
    required this.load,
  });
  final Object identity, scope;
  final Future<Uint8List> Function() load;

  @override
  Future<CachedBytesImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    CachedBytesImage key,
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
