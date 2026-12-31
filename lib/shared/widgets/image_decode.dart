import 'package:material_ui/material_ui.dart';

// Reuse nearby sizes across rotation and layout changes instead of caching
// a separate decoded bitmap for every pixel width.
const imageDecodeWidths = [320, 640, 960, 1280, 1600, 1920];

int imageDecodeWidth(
  double logicalWidth,
  double pixelRatio, {
  int maxWidth = 1600,
}) {
  final target = (logicalWidth * pixelRatio).ceil().clamp(1, maxWidth);
  return imageDecodeWidths
      .firstWhere((width) => width >= target, orElse: () => maxWidth)
      .clamp(1, maxWidth);
}

// Bound both axes so an unusually tall source cannot bypass the memory limit.
ResizeImage boundedImage(
  ImageProvider source,
  int width, {
  int? maxHeight = 1920,
}) {
  // Only full-screen viewers opt out of the preview height limit.
  if (maxHeight == null) return _ViewerImage(source, width);
  return ResizeImage(
    source,
    width: width,
    height: maxHeight,
    policy: ResizeImagePolicy.fit,
  );
}

class _ViewerImage extends ResizeImage {
  const _ViewerImage(super.imageProvider, int width)
    : super(width: width, policy: ResizeImagePolicy.fit);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    ResizeImageKey key,
    ImageErrorListener handleError,
  ) {
    super.resolveStreamForKey(configuration, stream, key, handleError);
    // Register after ImageCache so it has updated its live tracking first.
    // A retry may already own this key when an old stream loses its reader.
    stream.completer?.addOnLastListenerRemovedCallback(() {
      final cache = PaintingBinding.instance.imageCache;
      final status = cache.statusForKey(key);
      if (status.keepAlive && !status.live) {
        cache.evict(key, includeLive: false);
      }
    });
  }
}
