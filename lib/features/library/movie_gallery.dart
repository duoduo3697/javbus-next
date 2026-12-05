import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/catalog_image.dart';

class MovieGallery extends StatefulWidget {
  const MovieGallery({
    super.key,
    required this.item,
    required this.initialIndex,
  });
  final CatalogItem item;
  final int initialIndex;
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
    final images = widget.item.movieInfo!.images;
    return Scaffold(
      backgroundColor: const Color(0xff111113),
      appBar: AppBar(
        backgroundColor: const Color(0xff111113),
        foregroundColor: Colors.white,
        title: Text('${index + 1} / ${images.length}'),
      ),
      body: PageView.builder(
        controller: pages,
        itemCount: images.length,
        onPageChanged: (value) => setState(() => index = value),
        itemBuilder: (_, page) => _ZoomMovieImage(
          url: images[page].fullSize,
          referer: widget.item.pageUrl!,
        ),
      ),
    );
  }
}

class _ZoomMovieImage extends StatefulWidget {
  const _ZoomMovieImage({required this.url, required this.referer});
  final String url, referer;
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
