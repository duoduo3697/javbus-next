import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/catalog_image.dart';

class MovieGallery extends StatefulWidget {
  const MovieGallery({
    super.key,
    required this.item,
    required this.initialIndex,
  }) : coverOnly = false;
  const MovieGallery.cover({super.key, required this.item})
    : initialIndex = 0,
      coverOnly = true;
  final CatalogItem item;
  final int initialIndex;
  final bool coverOnly;
  @override
  State<MovieGallery> createState() => _MovieGalleryState();
}

class _MovieGalleryState extends State<MovieGallery> {
  late int index = widget.initialIndex;
  late final pages = PageController(initialPage: index);
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.coverOnly
        ? [
            MovieImage(
              '',
              widget.item.movieInfo?.fullCoverUrl ?? widget.item.coverUrl!,
            ),
          ]
        : widget.item.movieInfo!.images;
    return Scaffold(
      backgroundColor: const Color(0xff111113),
      appBar: AppBar(
        backgroundColor: const Color(0xff111113),
        foregroundColor: Colors.white,
        title: Text(
          widget.coverOnly ? '封面' : '${index + 1} / ${images.length}',
        ),
      ),
      body: SafeArea(
        child: PageView.builder(
          controller: pages,
          itemCount: images.length,
          onPageChanged: (value) => setState(() => index = value),
          itemBuilder: (_, page) => _ZoomMovieImage(
            url: images[page].fullSize,
            fallbackUrl: widget.coverOnly ? null : images[page].thumbnail,
            referer: widget.item.pageUrl!,
          ),
        ),
      ),
    );
  }
}

class _ZoomMovieImage extends StatefulWidget {
  const _ZoomMovieImage({
    required this.url,
    required this.referer,
    this.fallbackUrl,
  });
  final String url, referer;
  final String? fallbackUrl;
  @override
  State<_ZoomMovieImage> createState() => _ZoomMovieImageState();
}

class _ZoomMovieImageState extends State<_ZoomMovieImage> {
  final transform = TransformationController();
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: transform,
    builder: (_, _) => InteractiveViewer(
      transformationController: transform,
      panEnabled: transform.value.getMaxScaleOnAxis() > 1.01,
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: CatalogImage(
          url: widget.url,
          fallbackUrl: widget.fallbackUrl,
          referer: widget.referer,
          aspectRatio: null,
          fit: BoxFit.contain,
          maxDecodeWidth: 1920,
          maxDecodeHeight: null,
          backgroundColor: const Color(0xff111113),
        ),
      ),
    ),
  );
}
