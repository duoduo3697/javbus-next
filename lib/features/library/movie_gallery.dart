import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/zoom_gallery.dart';

class MovieGallery extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final images = coverOnly
        ? [
            MovieImage(
              item.coverUrl ?? '',
              item.movieInfo?.fullCoverUrl ?? item.coverUrl!,
            ),
          ]
        : item.movieInfo!.images;
    return ZoomGallery(
      initialIndex: initialIndex,
      count: images.length,
      title: coverOnly ? '封面' : null,
      builder: (_, page) => CatalogImage(
        url: images[page].fullSize,
        priority: true,
        fallbackUrl: images[page].thumbnail,
        referer: item.pageUrl!,
        aspectRatio: null,
        fit: BoxFit.contain,
        maxDecodeWidth: 1920,
        maxDecodeHeight: null,
        backgroundColor: const Color(0xff111113),
      ),
    );
  }
}
