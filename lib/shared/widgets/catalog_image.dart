import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog_image_provider.dart';
import 'image_decode.dart';
import 'image_retention.dart';
import 'cached_bytes_image.dart';
import '../data/disk_cache.dart';

/// Public images use their source page as Referer, without account cookies.
class CatalogImage extends ConsumerStatefulWidget {
  const CatalogImage({
    super.key,
    required this.url,
    required this.referer,
    this.fallbackUrl,
    this.priority = false,
    this.aspectRatio = .8,
    this.fit = BoxFit.cover,
    this.maxDecodeWidth = 1280,
    this.maxDecodeHeight = 1920,
    this.backgroundColor,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
  });
  final String url, referer;
  final String? fallbackUrl;
  final bool priority;
  final double? aspectRatio;
  final BoxFit fit;
  final int maxDecodeWidth;
  final int? maxDecodeHeight;
  final Color? backgroundColor;
  final BorderRadius borderRadius;

  @override
  ConsumerState<CatalogImage> createState() => _CatalogImageState();
}

class _CatalogImageState extends ConsumerState<CatalogImage> {
  int revision = 0;
  @override
  Widget build(BuildContext context) {
    if (widget.priority) {
      final uri = Uri.tryParse(widget.url);
      if (uri != null) ref.watch(catalogImagePriorityProvider(uri));
    }
    final source = catalogImageProvider((
      url: widget.url,
      referer: widget.referer,
    ));
    final scope = ref.watch(imageRetentionProvider);
    final load = ref.watch(catalogImageReaderProvider(widget.url));
    final referer = widget.referer;
    Future<void> retryImage(ImageProvider? decoded) async {
      await ref.read(diskCacheProvider)?.remove(publicImageKey(widget.url));
      await decoded?.evict();
      if (mounted) {
        ref.invalidate(source);
        setState(() => revision++);
      }
    }

    Widget retry([ImageProvider? decoded]) => Semantics(
      label: '图片加载失败，点击重试',
      button: true,
      excludeSemantics: true,
      onTap: () => retryImage(decoded),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => retryImage(decoded),
        child: const Center(child: Icon(FLucideIcons.imageOff)),
      ),
    );
    Widget unavailable([ImageProvider? decoded]) {
      if (widget.fallbackUrl == null ||
          widget.fallbackUrl!.isEmpty ||
          widget.fallbackUrl == widget.url) {
        return retry(decoded);
      }
      return Semantics(
        label: '原图不可用，点击重新加载原图',
        button: true,
        excludeSemantics: true,
        onTap: () => retryImage(decoded),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => retryImage(decoded),
          child: AbsorbPointer(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CatalogImage(
                  url: widget.fallbackUrl!,
                  referer: widget.referer,
                  priority: widget.priority,
                  aspectRatio: null,
                  fit: widget.fit,
                  maxDecodeWidth: widget.maxDecodeWidth,
                  maxDecodeHeight: widget.maxDecodeHeight,
                  backgroundColor: widget.backgroundColor,
                  borderRadius: widget.borderRadius,
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: ColoredBox(
                    color: const Color(0xcc111113),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      child: Text(
                        '原图不可用 · 仅缩略图',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final image = LayoutBuilder(
      builder: (context, constraints) {
        final decoded = boundedImage(
          CachedBytesImage(
            identity: (publicImageKey(widget.url), revision),
            scope: scope,
            load: () => load(referer),
          ),
          imageDecodeWidth(
            constraints.maxWidth,
            MediaQuery.devicePixelRatioOf(context),
            maxWidth: widget.maxDecodeWidth,
          ),
          maxHeight: widget.maxDecodeHeight,
        );
        return Image(
          key: ValueKey((scope, widget.url, revision)),
          image: decoded,
          fit: widget.fit,
          gaplessPlayback: true,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => unavailable(decoded),
        );
      },
    );
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: ColoredBox(
        color: widget.backgroundColor ?? context.theme.colors.muted,
        child: widget.aspectRatio == null
            ? image
            : AspectRatio(aspectRatio: widget.aspectRatio!, child: image),
      ),
    );
  }
}
