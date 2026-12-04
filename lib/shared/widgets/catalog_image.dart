import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// Public images use their source page as Referer, without account cookies.
class CatalogImage extends StatefulWidget {
  const CatalogImage({
    super.key,
    required this.url,
    required this.referer,
    this.aspectRatio = .8,
    this.fit = BoxFit.cover,
    this.maxDecodeWidth = 640,
    this.backgroundColor,
  });
  final String url, referer;
  final double? aspectRatio;
  final BoxFit fit;
  final int maxDecodeWidth;
  final Color? backgroundColor;
  @override
  State<CatalogImage> createState() => _CatalogImageState();
}

class _CatalogImageState extends State<CatalogImage> {
  int revision = 0;
  @override
  Widget build(BuildContext context) {
    final image = LayoutBuilder(
      builder: (context, constraints) {
        final width =
            (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil()
                .clamp(1, widget.maxDecodeWidth);
        return Image.network(
          widget.url,
          key: ValueKey('${widget.url}:$revision'),
          headers: {'Referer': widget.referer},
          cacheWidth: width,
          fit: widget.fit,
          excludeFromSemantics: true,
          loadingBuilder: (context, image, progress) => progress == null
              ? image
              : const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
          errorBuilder: (_, _, _) => Center(
            child: IconButton(
              tooltip: '图片加载失败，点击重试',
              icon: const Icon(FLucideIcons.imageOff),
              onPressed: () async {
                await ResizeImage.resizeIfNeeded(
                  width,
                  null,
                  NetworkImage(
                    widget.url,
                    headers: {'Referer': widget.referer},
                  ),
                ).evict();
                if (mounted) setState(() => revision++);
              },
            ),
          ),
        );
      },
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: widget.backgroundColor ?? context.theme.colors.muted,
        child: widget.aspectRatio == null
            ? image
            : AspectRatio(aspectRatio: widget.aspectRatio!, child: image),
      ),
    );
  }
}
