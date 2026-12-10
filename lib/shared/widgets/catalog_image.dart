import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog_image_provider.dart';
import 'image_decode.dart';
import '../data/disk_cache.dart';

/// Public images use their source page as Referer, without account cookies.
class CatalogImage extends ConsumerWidget {
  const CatalogImage({
    super.key,
    required this.url,
    required this.referer,
    this.fallbackUrl,
    this.aspectRatio = .8,
    this.fit = BoxFit.cover,
    this.maxDecodeWidth = 1280,
    this.maxDecodeHeight = 1920,
    this.backgroundColor,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
  });
  final String url, referer;
  final String? fallbackUrl;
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
          await ref.read(diskCacheProvider)?.remove(publicImageKey(url));
          await decoded?.evict();
          if (context.mounted) ref.invalidate(source);
        },
      ),
    );
    Widget unavailable([ImageProvider? decoded]) {
      if (fallbackUrl == null || fallbackUrl!.isEmpty || fallbackUrl == url) {
        return retry(decoded);
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          CatalogImage(
            url: fallbackUrl!,
            referer: referer,
            aspectRatio: null,
            fit: fit,
            maxDecodeWidth: maxDecodeWidth,
            maxDecodeHeight: maxDecodeHeight,
            backgroundColor: backgroundColor,
            borderRadius: borderRadius,
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: ColoredBox(
              color: const Color(0xcc111113),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(
                  '原图不可用 · 仅缩略图',
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.topRight,
            child: IconButton(
              tooltip: '重新加载原图',
              icon: const Icon(
                FLucideIcons.refreshCw,
                color: Colors.white,
                shadows: [Shadow(blurRadius: 3)],
              ),
              onPressed: () async {
                await ref.read(diskCacheProvider)?.remove(publicImageKey(url));
                await decoded?.evict();
                if (context.mounted) ref.invalidate(source);
              },
            ),
          ),
        ],
      );
    }

    final image = LayoutBuilder(
      builder: (context, constraints) => bytes.when(
        loading: () => const Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
        error: (_, _) => unavailable(),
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
            errorBuilder: (_, _, _) => unavailable(decoded),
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
