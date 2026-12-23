import 'package:material_ui/material_ui.dart';

class ZoomGallery extends StatefulWidget {
  const ZoomGallery({
    super.key,
    required this.initialIndex,
    required this.count,
    required this.builder,
    this.title,
  });
  final int initialIndex, count;
  final String? title;
  final IndexedWidgetBuilder builder;
  @override
  State<ZoomGallery> createState() => _GalleryState();
}

class _GalleryState extends State<ZoomGallery> {
  late int index = widget.initialIndex;
  late final pages = PageController(initialPage: index);
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff111113),
      appBar: AppBar(
        backgroundColor: const Color(0xff111113),
        foregroundColor: Colors.white,
        title: Text(widget.title ?? '${index + 1} / ${widget.count}'),
      ),
      body: SafeArea(
        child: PageView.builder(
          controller: pages,
          itemCount: widget.count,
          onPageChanged: (value) => setState(() => index = value),

          itemBuilder: (context, page) =>
              _ZoomImage(child: widget.builder(context, page)),
        ),
      ),
    );
  }
}

class _ZoomImage extends StatefulWidget {
  const _ZoomImage({required this.child});
  final Widget child;
  @override
  State<_ZoomImage> createState() => _ZoomImageState();
}

class _ZoomImageState extends State<_ZoomImage> {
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
      child: Center(child: widget.child),
    ),
  );
}
