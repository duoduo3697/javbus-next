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
}) => ResizeImage(
  source,
  width: width,
  height: maxHeight,
  policy: ResizeImagePolicy.fit,
);
