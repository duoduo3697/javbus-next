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
          physics: const NeverScrollableScrollPhysics(),
          itemCount: widget.count,
          onPageChanged: (value) => setState(() => index = value),

          itemBuilder: (context, page) => PreviewImage(
            onSwipe: (direction) =>
                turnImage(context, pages, index, widget.count, direction),
            child: widget.builder(context, page),
          ),
        ),
      ),
    );
  }
}

void turnImage(
  BuildContext context,
  PageController pages,
  int index,
  int count,
  int direction,
) {
  if (!pages.hasClients || pages.position.isScrollingNotifier.value) return;
  final next = index + direction;
  if (next < 0 || next >= count) return;
  if (MediaQuery.disableAnimationsOf(context)) {
    pages.jumpToPage(next);
    return;
  }
  pages.animateToPage(
    next,
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
  );
}

// Keep the source visible beneath a pulled-down preview.
class ImagePreviewRoute extends PageRouteBuilder<void> {
  ImagePreviewRoute({required WidgetBuilder builder})
    : super(
        opaque: false,
        pageBuilder: (context, _, _) => builder(context),
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 150),
      );
  final pull = ValueNotifier<double>(0);
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return FadeTransition(
      opacity: animation,
      child: ValueListenableBuilder<double>(
        valueListenable: pull,
        child: child,
        builder: (context, dy, child) => TweenAnimationBuilder<double>(
          tween: Tween(end: dy),
          duration: dy == 0 ? const Duration(milliseconds: 160) : Duration.zero,
          curve: Curves.easeOutCubic,
          child: child,
          builder: (context, y, child) {
            final factor = (y / MediaQuery.sizeOf(context).height).clamp(
              0.0,
              1.0,
            );
            return Transform.translate(
              offset: Offset(0, y),
              child: Transform.scale(
                scale: 1 - .28 * factor,
                child: Opacity(opacity: 1 - .65 * factor, child: child),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    pull.dispose();
    super.dispose();
  }
}

class PreviewImage extends StatefulWidget {
  const PreviewImage({
    super.key,
    required this.child,
    this.onSwipe,
    this.onLongPress,
    this.enabled = true,
    this.controller,
  });
  final Widget child;
  final ValueChanged<int>? onSwipe;
  final ValueChanged<Offset>? onLongPress;
  final bool enabled;
  final TransformationController? controller;
  @override
  State<PreviewImage> createState() => _PreviewImageState();
}

class _PreviewImageState extends State<PreviewImage>
    with SingleTickerProviderStateMixin {
  late final transform = widget.controller ?? TransformationController();
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Animation<Matrix4>? tween;
  final pointers = <int>{};
  Offset? start;
  bool multiple = false, startedZoomed = false, longPressed = false;
  Offset doubleTap = Offset.zero;

  @override
  void initState() {
    super.initState();
    animation.addListener(() {
      if (tween != null) transform.value = tween!.value;
    });
  }

  bool get canSwipe =>
      widget.enabled &&
      !multiple &&
      !startedZoomed &&
      !longPressed &&
      transform.value.getMaxScaleOnAxis() <= 1.01;
  bool downward(Offset delta) => delta.dy > delta.dx.abs() * 1.3;
  void pull(double dy) {
    final route = ModalRoute.of(context);
    if (route is ImagePreviewRoute && route.isCurrent) route.pull.value = dy;
  }

  void zoom() {
    if (widget.controller != null) {
      final scale = transform.value.getMaxScaleOnAxis() > 1.01 ? 1.0 : 2.0;
      transform.value = Matrix4.diagonal3Values(scale, scale, 1);
      return;
    }
    final target = transform.value.getMaxScaleOnAxis() > 1.01
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(-doubleTap.dx, -doubleTap.dy, 0, 1)
            ..scaleByDouble(2, 2, 1, 1));
    if (MediaQuery.disableAnimationsOf(context)) {
      transform.value = target;
      return;
    }
    tween = Matrix4Tween(
      begin: transform.value,
      end: target,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
    animation.forward(from: 0);
  }

  @override
  void dispose() {
    animation.dispose();
    if (widget.controller == null) transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      animation.stop();
      if (pointers.isEmpty) {
        start = event.position;
        longPressed = false;
        multiple = false;
        startedZoomed = transform.value.getMaxScaleOnAxis() > 1.01;
      } else {
        multiple = true;
        pull(0);
      }
      pointers.add(event.pointer);
    },
    onPointerMove: (event) {
      if (!canSwipe || pointers.length != 1) return;
      final delta = event.position - start!;
      pull(downward(delta) && delta.dy > 10 ? delta.dy : 0);
    },
    onPointerCancel: (event) {
      pull(0);
      pointers.remove(event.pointer);
      multiple = true;
    },
    onPointerUp: (event) {
      pointers.remove(event.pointer);
      final delta = event.position - (start ?? event.position);
      if (pointers.isNotEmpty) return;
      final route = ModalRoute.of(context);
      if (canSwipe &&
          delta.dy > 100 &&
          downward(delta) &&
          route?.isCurrent == true &&
          Navigator.canPop(context)) {
        Navigator.of(context).pop();
        return;
      }
      pull(0);
      if (canSwipe &&
          delta.dx.abs() > 60 &&
          delta.dx.abs() > delta.dy.abs() * 1.3) {
        widget.onSwipe?.call(delta.dx < 0 ? 1 : -1);
      }
    },
    child: GestureDetector(
      onDoubleTapDown: (event) => doubleTap = event.localPosition,
      onDoubleTap: zoom,
      onLongPressStart: widget.onLongPress == null
          ? null
          : (event) {
              longPressed = true;
              pull(0);
              widget.onLongPress!(event.globalPosition);
            },
      child: ListenableBuilder(
        listenable: transform,
        builder: (_, _) => InteractiveViewer(
          transformationController: transform,
          alignment: widget.controller == null ? null : Alignment.center,
          panEnabled: transform.value.getMaxScaleOnAxis() > 1.01,
          minScale: 1,
          maxScale: 4,
          child: Center(child: widget.child),
        ),
      ),
    ),
  );
}
