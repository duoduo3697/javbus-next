import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog_image_provider.dart';
import 'image_decode.dart';

/// Public images use their source page as Referer, without account cookies.
class CatalogImage extends ConsumerWidget {
  const CatalogImage({
    super.key,
    required this.url,
    required this.referer,
    this.aspectRatio = .8,
    this.fit = BoxFit.cover,
    this.maxDecodeWidth = 1280,
    this.maxDecodeHeight = 1920,
    this.backgroundColor,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
  });
  final String url, referer;
  final double? aspectRatio;
  final BoxFit fit;
  final int maxDecodeWidth;
  final int? maxDecodeHeight;
  final Color? backgroundColor;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = catalogImageProvider((url: url, referer: referer));
    final bytes = ref.watch(source);
    Widget retry([ImageProvider? decoded]) => Center(
      child: IconButton(
        tooltip: '图片加载失败，点击重试',
        icon: const Icon(FLucideIcons.imageOff),
        onPressed: () async {
          await decoded?.evict();
          if (context.mounted) ref.invalidate(source);
        },
      ),
    );
    final image = LayoutBuilder(
      builder: (context, constraints) => bytes.when(
        loading: () => const Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
        error: (_, _) => retry(),
        data: (data) {
          final decoded = boundedImage(
            MemoryImage(data),
            imageDecodeWidth(
              constraints.maxWidth,
              MediaQuery.devicePixelRatioOf(context),
              maxWidth: maxDecodeWidth,
            ),
            maxHeight: maxDecodeHeight,
          );
          return Image(
            image: decoded,
            fit: fit,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => retry(decoded),
          );
        },
      ),
    );
    return ClipRRect(
      borderRadius: borderRadius,
      child: ColoredBox(
        color: backgroundColor ?? context.theme.colors.muted,
        child: aspectRatio == null
            ? image
            : AspectRatio(aspectRatio: aspectRatio!, child: image),
      ),
    );
  }
}
