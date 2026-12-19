part of 'movie_cards.dart';

class _MovieAnchor {
  _MovieAnchor(this.context);
  final BuildContext context;
}

_MovieAnchor? _hitMovie(PointerDownEvent event) {
  final hit = HitTestResult();
  WidgetsBinding.instance.hitTestInView(hit, event.position, event.viewId);
  return hit.path
      .map((entry) => entry.target)
      .whereType<RenderMetaData>()
      .map((target) => target.metaData)
      .whereType<_MovieAnchor>()
      .firstOrNull;
}

// A second finger cancels card taps; a single finger still belongs to scrolling.
class _MoviePinchRecognizer extends OneSequenceGestureRecognizer {
  final starts = <int, Offset>{};
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _hitMovie(event) != null && super.isPointerAllowed(event);
  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer);
    starts[event.pointer] = event.position;
    if (starts.length == 2) resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent &&
        starts.length == 1 &&
        (event.position - starts[event.pointer]!).distance > kTouchSlop) {
      resolve(GestureDisposition.rejected);
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (starts.length == 1) resolve(GestureDisposition.rejected);
      starts.remove(event.pointer);
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void rejectGesture(int pointer) {
    resolvePointer(pointer, GestureDisposition.rejected);
    starts.remove(pointer);
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    starts.clear();
  }

  @override
  String get debugDescription => 'movie card pinch';
}

class _MovieReflow extends StatefulWidget {
  const _MovieReflow({required this.child});
  final Widget child;
  @override
  State<_MovieReflow> createState() => _MovieReflowState();
}

class _MovieReflowState extends State<_MovieReflow>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Rect? previous;
  Size? layoutSize;
  double previousScroll = 0;
  Offset delta = Offset.zero;
  double xScale = 1, yScale = 1;
  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (layoutSize != constraints.biggest) {
        layoutSize = constraints.biggest;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final box = context.findRenderObject();
          if (box is! RenderBox || !box.attached) return;
          final current = box.localToGlobal(Offset.zero) & box.size;
          final scroll = Scrollable.maybeOf(context)?.position.pixels ?? 0;
          final old = previous?.shift(Offset(0, previousScroll - scroll));
          previous = current;
          previousScroll = scroll;
          if (old == null ||
              old.isEmpty ||
              !old.isFinite ||
              !current.isFinite ||
              current.isEmpty ||
              MediaQuery.disableAnimationsOf(context)) {
            return;
          }
          delta = old.topLeft - current.topLeft;
          xScale = old.width / current.width;
          yScale = old.height / current.height;
          animation.forward(from: 0);
        });
      }
      return AnimatedBuilder(
        animation: animation,
        child: widget.child,
        builder: (context, child) {
          final t = 1 - Curves.easeOutCubic.transform(animation.value);
          return Transform(
            alignment: Alignment.topLeft,
            transform: Matrix4.identity()
              ..translateByDouble(delta.dx * t, delta.dy * t, 0, 1)
              ..scaleByDouble(1 + (xScale - 1) * t, 1 + (yScale - 1) * t, 1, 1),
            child: child,
          );
        },
      );
    },
  );
}

/// Raw multi-touch observes only card hits; it does not compete with image zoom.
class MovieCardGestures extends ConsumerStatefulWidget {
  const MovieCardGestures({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<MovieCardGestures> createState() => _MovieCardGesturesState();
}

class _MovieCardGesturesState extends ConsumerState<MovieCardGestures> {
  final points = <int, Offset>{};
  _MovieAnchor? anchor;
  ScrollHoldController? hold;
  double? distance;
  bool changed = false, saving = false;
  bool hinted = false;

  void hint() {
    if (hinted || !movieTablet(context)) return;
    hinted = true;
    final preferences = ref.read(preferencesProvider);
    if (preferences.getBool('movieCardGestureHint') == true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      showMessage('双指张开或捏合，调整卡片大小');
      try {
        await preferences.setBool('movieCardGestureHint', true);
      } catch (_) {
        /* A hint must not interrupt browsing. */
      }
    });
  }

  void down(PointerDownEvent event) {
    if (!movieTablet(context) || saving) return;
    if (points.isEmpty) {
      final hit = HitTestResult();
      WidgetsBinding.instance.hitTestInView(hit, event.position, event.viewId);
      anchor = hit.path
          .map((entry) => entry.target)
          .whereType<RenderMetaData>()
          .map((target) => target.metaData)
          .whereType<_MovieAnchor>()
          .firstOrNull;
      changed = false;
    }
    if (anchor == null) return;
    if (points.isNotEmpty && _hitMovie(event) == null) {
      changed = true;
      return;
    }
    points[event.pointer] = event.position;
    if (points.length == 2) {
      distance = (points.values.first - points.values.last).distance;
      final scroll = Scrollable.maybeOf(anchor!.context);
      hold = scroll?.position.hold(() {});
    } else if (points.length > 2) {
      changed = true;
    }
  }

  void move(PointerMoveEvent event) {
    if (!points.containsKey(event.pointer)) return;
    points[event.pointer] = event.position;
    if (points.length != 2 || changed || distance == null || distance! < 24) {
      return;
    }
    final scale =
        (points.values.first - points.values.last).distance / distance!;
    if (scale > 1.22 || scale < .82) {
      changed = true;
      unawaited(change(scale > 1.22 ? 1 : -1, anchor));
    }
  }

  Future<void> change(int step, _MovieAnchor? target) async {
    if (saving) return;
    final size = ref.read(movieCardSizeProvider);
    final index = (size.index + step).clamp(0, 2);
    if (index == size.index) return;
    final source = target?.context;
    final scroll = source != null && source.mounted
        ? Scrollable.maybeOf(source)
        : null;
    final box = source != null && source.mounted
        ? source.findRenderObject()
        : null;
    final before = box is RenderBox && box.attached
        ? box.localToGlobal(Offset.zero).dy
        : null;
    saving = true;
    try {
      await ref
          .read(movieCardSizeProvider.notifier)
          .select(MovieCardSize.values[index]);
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            source == null ||
            !source.mounted ||
            before == null ||
            scroll == null ||
            !scroll.mounted) {
          return;
        }
        final after = source.findRenderObject();
        if (after is RenderBox && after.attached) {
          final delta = after.localToGlobal(Offset.zero).dy - before;
          final position = scroll.position;
          position.jumpTo(
            (position.pixels + delta).clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            ),
          );
        }
      });
      showMessage(switch (index) {
        0 => '小卡片',
        1 => '中卡片',
        _ => '大卡片',
      });
    } catch (_) {
      if (mounted) showMessage('卡片大小未保存，请重试');
    } finally {
      saving = false;
    }
  }

  String? message;
  Timer? timer;
  void showMessage(String value) {
    timer?.cancel();
    setState(() => message = value);
    timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => message = null);
    });
  }

  void up(PointerEvent event) {
    points.remove(event.pointer);
    if (points.length < 2) {
      hold?.cancel();
      hold = null;
      distance = null;
    }
    if (points.isEmpty) anchor = null;
  }

  @override
  void dispose() {
    timer?.cancel();
    hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: {
      _MoviePinchRecognizer:
          GestureRecognizerFactoryWithHandlers<_MoviePinchRecognizer>(
            _MoviePinchRecognizer.new,
            (_) {},
          ),
    },
    child: Listener(
      onPointerDown: down,
      onPointerMove: move,
      onPointerUp: up,
      onPointerCancel: up,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (message != null)
            Positioned(
              bottom: 80,
              left: 24,
              right: 24,
              child: IgnorePointer(
                child: Center(
                  child: Material(
                    color: const Color(0xff26262b),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        message!,
                        style: const TextStyle(color: Colors.white),
                        semanticsLabel: message,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
