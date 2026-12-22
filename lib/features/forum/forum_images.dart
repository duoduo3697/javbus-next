import 'dart:typed_data';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'saved_images_repository.dart';
import 'forum_image_status.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/platform_actions.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/image_decode.dart';
import '../../shared/widgets/image_retention.dart';
import '../auth/auth_repository.dart';
import '../profile/profile_repository.dart';
import '../profile/profile_widgets.dart';

typedef ForumMediaLoader = Future<Uint8List> Function(Uri uri, Uri referer);
final forumMediaLoaderProvider = Provider<ForumMediaLoader>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  final cache = ref.watch(diskCacheProvider);
  final saved = ref.read(savedImagesRepositoryProvider);
  return (uri, referer) async {
    if (auth == null) throw const CatalogFailure('图片会话不可用');
    if (cache == null) return auth.client.media(uri, referer: referer);
    await auth.requireSession();
    final ticket = auth.revision;
    final owner = auth.user!.owner;
    final key = privateImageKey(owner, uri.toString());
    final forceNetwork = cache.consumeReload(key);
    final bytes = await cache.load(key, () async {
      final local = forceNetwork
          ? null
          : await saved.bytesForUrl(owner, uri.toString());
      auth.check(ticket);
      return local ?? await auth.client.media(uri, referer: referer);
    });
    auth.check(ticket);
    return bytes;
  };
});
final forumImageProvider = FutureProvider.autoDispose
    .family<Uint8List, ({String url, String referer, String owner})>((
      ref,
      key,
    ) async {
      protectCacheEntry(
        ref,
        ref.read(diskCacheProvider),
        privateImageKey(key.owner, key.url),
      );
      final cache = ref.watch(imageRetentionProvider);
      final owner =
          ref.watch(profileProvider.select((p) => p.asData?.value.owner)) ??
          (await ref.read(profileProvider.future)).owner;
      if (owner != key.owner) throw const CatalogFailure('账号状态已变化');
      final data = await ref.read(forumMediaLoaderProvider)(
        Uri.parse(key.url),
        Uri.parse(key.referer),
      );
      if (!ref.mounted ||
          ref.read(profileProvider).asData?.value.owner != owner) {
        throw const CatalogFailure('账号状态已变化');
      }
      final link = ref.keepAlive();
      cache.retain(key, data.lengthInBytes, link.close);
      ref.onCancel(() {
        // Pressure can evict a still-visible image. Retain it again when it
        // actually leaves the viewport, within the same bounded LRU budget.
        if (!cache.touch(key)) {
          scheduleMicrotask(() {
            if (ref.mounted) {
              cache.retain(key, data.lengthInBytes, ref.keepAlive().close);
            }
          });
        }
      });
      ref.onResume(() => cache.touch(key));
      ref.onDispose(() {
        cache.forget(key);
        // Authenticated image bytes stay with visible consumers, including the
        // decoded cache keys. Disk files remain in their account partition.
        unawaited(
          ResizeImage.resizeIfNeeded(96, null, MemoryImage(data)).evict(),
        );
        unawaited(
          ResizeImage.resizeIfNeeded(192, null, MemoryImage(data)).evict(),
        );
        unawaited(
          boundedImage(MemoryImage(data), 1920, maxHeight: null).evict(),
        );
        for (final width in imageDecodeWidths) {
          unawaited(boundedImage(MemoryImage(data), width).evict());
        }
      });

      return data;
    }, retry: (_, _) => null);

class ForumAvatar extends ConsumerWidget {
  const ForumAvatar({
    super.key,
    required this.name,
    required this.url,
    required this.referer,
    this.size = 32,
    this.onTap,
    this.onTapLabel,
    this.alignment = Alignment.center,
    this.placeholder,
  });
  final Alignment alignment;
  final Widget? placeholder;
  final String name, referer;
  final String? url;
  final double size;
  final VoidCallback? onTap;
  final String? onTapLabel;
  Widget _target(Widget avatar) => onTap == null
      ? avatar
      : Semantics(
          container: true,
          excludeSemantics: true,
          button: true,
          label: onTapLabel ?? '查看$name的空间',
          onTap: onTap,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular((size < 48 ? 48 : size) / 2),
            child: SizedBox.square(
              dimension: size < 48 ? 48 : size,
              child: Align(alignment: alignment, child: avatar),
            ),
          ),
        );
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = placeholder ?? PersonAvatar(name: name, size: size);
    if (url == null) return _target(fallback);
    final owner = ref.watch(profileProvider).asData?.value.owner ?? 'loading';
    final data = ref.watch(
      forumImageProvider((url: url!, referer: referer, owner: owner)),
    );
    return _target(
      Semantics(
        label: '$name的头像',
        image: true,
        child: SizedBox.square(
          dimension: size,
          child: ClipOval(
            child: data.when(
              loading: () => fallback,
              error: (_, _) => fallback,
              data: (bytes) => Image.memory(
                bytes,
                cacheWidth: size > 32 ? 192 : 96,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Read the encoded header without decoding an unbounded full-size bitmap.
final forumImageSizeProvider = FutureProvider.autoDispose
    .family<Size, ({String url, String referer, String owner})>((
      ref,
      key,
    ) async {
      final bytes = await ref.watch(forumImageProvider(key).future);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          return Size(
            descriptor.width.toDouble(),
            descriptor.height.toDouble(),
          );
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    });

class ForumImageView extends ConsumerStatefulWidget {
  const ForumImageView({
    super.key,
    required this.image,
    required this.referer,
    this.full = false,
    this.signature = false,
    this.onOpen,
    this.fit = BoxFit.contain,
    this.initialSize,
    this.onSize,
  });
  final ForumImage image;
  final String referer;
  final bool full;
  final bool signature;
  final VoidCallback? onOpen;
  final BoxFit fit;
  final Size? initialSize;
  final ValueChanged<Size>? onSize;
  @override
  ConsumerState<ForumImageView> createState() => _ForumImageViewState();
}

class _ForumImageViewState extends ConsumerState<ForumImageView> {
  bool checking = false, checked = false;
  ForumImage get image => widget.image;
  String get referer => widget.referer;
  bool get full => widget.full;
  bool get signature => widget.signature;
  BoxFit get fit => widget.fit;
  VoidCallback? get onOpen => widget.onOpen;

  @override
  void didUpdateWidget(ForumImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.url != image.url || oldWidget.referer != referer) {
      checking = false;
      checked = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (image.localPath != null) {
      final local = Image(
        image: boundedImage(
          FileImage(File(image.localPath!)),
          full ? 1920 : 480,
          maxHeight: full ? null : 1920,
        ),
        width: full ? null : image.width,
        height: full ? null : image.height,
        fit: fit,
        errorBuilder: (_, _, _) =>
            const Center(child: Icon(FLucideIcons.imageOff)),
      );
      return full || fit != BoxFit.contain
          ? local
          : Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              heightFactor: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: local,
              ),
            );
    }
    final owner = ref.watch(profileProvider).asData?.value.owner ?? 'loading';
    final provider = forumImageProvider((
      url: image.url,
      referer: referer,
      owner: owner,
    ));
    final data = ref.watch(provider);
    final bytes = data.asData?.value;
    Future<void> retry() async {
      if (checking) return;
      setState(() => checking = true);
      await ref
          .read(diskCacheProvider)
          ?.reloadImage(privateImageKey(owner, image.url));
      if (!mounted) return;
      ref.invalidate(provider);
      try {
        await ref.read(provider.future);
      } catch (_) {
        // The shared inline status displays this request's actual failure.
      } finally {
        if (mounted) {
          setState(() {
            checking = false;
            checked = true;
          });
        }
      }
    }

    Widget notice(String message, {bool removed = false}) {
      final foreground = full
          ? Colors.white70
          : context.theme.colors.mutedForeground;
      final label = checking
          ? '正在检查…'
          : '$message · ${removed ? (checked ? '再次检查' : '重新检查') : '点击重试'}';
      final target = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: signature ? 300 : 400),
        child: Tooltip(
          message: signature ? '重试签名图片' : '重新检查原图',
          child: TextButton(
            onPressed: checking ? null : retry,
            style: TextButton.styleFrom(
              foregroundColor: foreground,
              disabledForegroundColor: foreground,
              backgroundColor: full
                  ? const Color(0xff242427)
                  : context.theme.colors.muted,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(FLucideIcons.imageOff, size: 16, color: foreground),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(label, style: const TextStyle(fontSize: 13)),
                ),
                const SizedBox(width: 8),
                if (checking)
                  SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: foreground,
                    ),
                  )
                else
                  const Icon(FLucideIcons.rotateCw, size: 14),
              ],
            ),
          ),
        ),
      );
      return Semantics(
        liveRegion: true,
        child: Align(
          alignment: full ? Alignment.center : Alignment.centerLeft,
          child: target,
        ),
      );
    }

    if (checking) return notice('正在检查…');
    if (bytes != null && isRemovedForumImage(image.url, bytes)) {
      return notice(
        signature
            ? (checked ? '签名图片仍已失效' : '签名图片已失效')
            : (checked ? '原图仍已失效' : '原图已失效'),
        removed: true,
      );
    }
    if (data.hasError) return notice('加载失败');
    if (signature) {
      Widget unavailable() => notice('加载失败');
      // A host can return a valid bitmap containing its removal notice. Bound
      // every signature image, including those that decode successfully.
      return Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: data.when(
            loading: () => const SizedBox(
              height: 48,
              child: Center(
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
            error: (_, _) => unavailable(),
            data: (bytes) => Image(
              image: boundedImage(MemoryImage(bytes), 640),
              width: 240,
              height: 144,
              fit: BoxFit.contain,
              semanticLabel: '用户签名图片',
              frameBuilder: (_, child, frame, _) =>
                  frame == null || onOpen == null
                  ? child
                  : Semantics(
                      button: true,
                      label: '查看签名图片',
                      child: InkWell(onTap: onOpen, child: child),
                    ),
              errorBuilder: (_, _, _) => unavailable(),
            ),
          ),
        ),
      );
    }
    final dimensions =
        full ||
            fit != BoxFit.contain ||
            (image.width != null && image.height != null)
        ? null
        : ref.watch(
            forumImageSizeProvider((
              url: image.url,
              referer: referer,
              owner: owner,
            )),
          );
    final measured = dimensions?.asData?.value;
    if (measured != null) widget.onSize?.call(measured);
    final natural = measured ?? widget.initialSize;
    final width =
        image.width ??
        (image.height != null && natural != null
            ? image.height! * natural.aspectRatio
            : natural?.width);
    final height =
        image.height ??
        (image.width != null && natural != null
            ? image.width! / natural.aspectRatio
            : natural?.height);
    final color = full ? const Color(0xff111113) : context.theme.colors.muted;
    Widget placeholder() => LayoutBuilder(
      builder: (context, bounds) {
        final w = width, h = height;
        final factor = w == null ? 1.0 : (bounds.maxWidth / w).clamp(0.0, 1.0);
        return SizedBox(
          width: w == null ? null : w * factor,
          height: w != null && h != null ? h * factor : 96,
          child: const Center(
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
    );
    Widget child = data.when(
      loading: placeholder,
      error: (_, _) => notice('加载失败'),
      data: (bytes) =>
          dimensions != null &&
              natural == null &&
              (image.width == null || image.height == null)
          ? dimensions.hasError
                ? notice('图片无法显示')
                : placeholder()
          : LayoutBuilder(
              builder: (context, bounds) {
                double? w = full || fit != BoxFit.contain ? null : width;
                double? h = full || fit != BoxFit.contain ? null : height;
                if (w != null && h != null) {
                  final scale = math.min(
                    1.0,
                    math.min(bounds.maxWidth / w, bounds.maxHeight / h),
                  );
                  w *= scale;
                  h *= scale;
                }
                return Image(
                  image: boundedImage(
                    MemoryImage(bytes),
                    full
                        ? 1920
                        : imageDecodeWidth(
                            bounds.maxWidth,
                            MediaQuery.devicePixelRatioOf(context),
                          ),
                    maxHeight: full ? null : 1920,
                  ),
                  width: w,
                  height: h,
                  fit: fit,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => notice('图片无法显示'),
                );
              },
            ),
    );
    child = ClipRRect(
      borderRadius: BorderRadius.circular(full ? 0 : 12),
      child: ColoredBox(color: color, child: child),
    );
    return full || fit != BoxFit.contain
        ? child
        : Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: child,
          );
  }
}

class ForumImageGallery extends ConsumerStatefulWidget {
  const ForumImageGallery({
    super.key,
    required this.images,
    required this.referer,
    required this.owner,
    required this.initialIndex,
    this.postId,
    this.postSource,
    this.showMenu = false,
  });
  final List<ForumImage> images;
  final String referer, owner;
  final int initialIndex;
  final String? postId;
  final Future<ImagePostSource> Function()? postSource;
  final bool showMenu;
  @override
  ConsumerState<ForumImageGallery> createState() => _ForumImageGalleryState();
}

class _ForumImageGalleryState extends ConsumerState<ForumImageGallery> {
  late int index = widget.initialIndex;
  late final pages = PageController(initialPage: index);
  bool saving = false;
  @override
  void initState() {
    super.initState();
    if (widget.showMenu) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) menu(Offset(MediaQuery.sizeOf(context).width / 2, 120));
      });
    }
  }

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final bytes = await _bytes();
      originalImageExtension(bytes);
      if (!mounted ||
          ref.read(profileProvider).asData?.value.owner != widget.owner) {
        return;
      }
      await ref.read(platformActionsProvider).saveImage(bytes);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('图片已保存到相册')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is RemovedForumImage
                  ? error.message
                  : '图片未保存，请检查图片或相册权限后重试',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<Uint8List> _bytes([ForumImage? selected]) async {
    final image = selected ?? widget.images[index];
    final bytes = image.localPath != null
        ? await File(image.localPath!).readAsBytes()
        : await ref.read(
            forumImageProvider((
              url: image.url,
              referer: widget.referer,
              owner: widget.owner,
            )).future,
          );
    if (isRemovedForumImage(image.url, bytes)) throw const RemovedForumImage();
    return bytes;
  }

  Future<void> menu(Offset position) async {
    if (saving) return;
    List<SavedPostImage> saved;
    try {
      saved = widget.postId == null
          ? []
          : await ref.read(savedImagesProvider(widget.owner).future);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('图片收藏读取失败，请重试')));
      }
      return;
    }
    if (!mounted) return;
    final existing = saved
        .where(
          (i) =>
              i.post.id == widget.postId && i.url == widget.images[index].url,
        )
        .firstOrNull;
    final selected = await chooseAppMenu<String>(
      context,
      label: '图片操作',
      position: position,
      items: [
        if (widget.postSource != null)
          AppMenuItem(
            value: 'favorite',
            label: existing == null ? '收藏到应用' : '取消收藏',
            icon: existing == null ? FLucideIcons.heart : FLucideIcons.heartOff,
          ),
        const AppMenuItem(
          value: 'save',
          label: '保存到相册',
          icon: FLucideIcons.download,
        ),
      ],
    );
    if (!mounted ||
        selected == null ||
        ref.read(profileProvider).asData?.value.owner != widget.owner) {
      return;
    }
    if (selected == 'save') {
      await save();
      return;
    }
    setState(() => saving = true);
    try {
      final repository = ref.read(savedImagesRepositoryProvider);
      if (existing != null) {
        await repository.remove(widget.owner, existing);
      } else {
        final image = widget.images[index];
        final bytes = await _bytes(image);
        final source = await widget.postSource!();
        if (!mounted ||
            ref.read(profileProvider).asData?.value.owner != widget.owner) {
          return;
        }
        await repository.add(widget.owner, source, image.url, bytes);
      }
      ref.invalidate(savedImagesProvider(widget.owner));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(existing == null ? '图片已收藏' : '已取消图片收藏')),
        );
        if (existing != null && widget.images[index].localPath != null) {
          Navigator.pop(context);
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is RemovedForumImage
                  ? error.message
                  : '图片收藏未完成，请检查存储空间或网络后重试',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sameOwner =
        ref.watch(profileProvider).asData?.value.owner == widget.owner;
    return Scaffold(
      backgroundColor: const Color(0xff111113),
      appBar: AppBar(
        backgroundColor: const Color(0xff111113),
        foregroundColor: Colors.white,
        title: Text('${index + 1} / ${widget.images.length}'),
        actions: [
          if (sameOwner)
            IconButton(
              tooltip: '图片操作',
              onPressed: saving
                  ? null
                  : () => menu(
                      Offset(
                        MediaQuery.sizeOf(context).width - 24,
                        kToolbarHeight,
                      ),
                    ),
              icon: saving
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(FLucideIcons.ellipsis),
            ),
        ],
      ),
      body: !sameOwner
          ? const Center(child: StatusView(message: '账号状态已变化，请返回重试'))
          : PageView.builder(
              physics: const NeverScrollableScrollPhysics(),
              controller: pages,
              onPageChanged: (v) => setState(() => index = v),
              itemCount: widget.images.length,
              itemBuilder: (_, i) => _ZoomForumImage(
                image: widget.images[i],
                referer: widget.referer,
                onLongPress: menu,
                onSwipe: (direction) {
                  if (saving || pages.position.isScrollingNotifier.value) {
                    return;
                  }
                  final next = (index + direction).clamp(
                    0,
                    widget.images.length - 1,
                  );
                  if (next == index) return;
                  pages.animateToPage(
                    next,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                  );
                },
              ),
            ),
    );
  }
}

class _ZoomForumImage extends StatefulWidget {
  const _ZoomForumImage({
    required this.image,
    required this.referer,
    required this.onLongPress,
    required this.onSwipe,
  });
  final ForumImage image;
  final String referer;
  final ValueChanged<Offset> onLongPress;
  final ValueChanged<int> onSwipe;
  @override
  State<_ZoomForumImage> createState() => _ZoomForumImageState();
}

class _ZoomForumImageState extends State<_ZoomForumImage>
    with SingleTickerProviderStateMixin {
  final transform = TransformationController();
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

  void zoom() {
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
    transform.dispose();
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
      }
      pointers.add(event.pointer);
    },
    onPointerCancel: (event) {
      pointers.remove(event.pointer);
      multiple = true;
    },
    onPointerUp: (event) {
      pointers.remove(event.pointer);
      final delta = event.position - (start ?? event.position);
      if (pointers.isEmpty &&
          !multiple &&
          !startedZoomed &&
          !longPressed &&
          transform.value.getMaxScaleOnAxis() <= 1.01 &&
          delta.dx.abs() > 60 &&
          delta.dx.abs() > delta.dy.abs() * 1.3) {
        widget.onSwipe(delta.dx < 0 ? 1 : -1);
      }
    },
    child: GestureDetector(
      onDoubleTapDown: (event) => doubleTap = event.localPosition,
      onDoubleTap: zoom,
      onLongPressStart: (event) {
        longPressed = true;
        widget.onLongPress(event.globalPosition);
      },
      child: ListenableBuilder(
        listenable: transform,
        builder: (_, _) => InteractiveViewer(
          transformationController: transform,
          panEnabled: transform.value.getMaxScaleOnAxis() > 1.01,
          minScale: 1,
          maxScale: 4,
          child: Center(
            child: ForumImageView(
              image: widget.image,
              referer: widget.referer,
              full: true,
            ),
          ),
        ),
      ),
    ),
  );
}
