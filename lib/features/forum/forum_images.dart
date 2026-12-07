import 'dart:typed_data';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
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
  return (uri, referer) {
    if (auth == null) throw const CatalogFailure('图片会话不可用');
    return auth.client.media(uri, referer: referer);
  };
});
final forumImageProvider = FutureProvider.autoDispose
    .family<Uint8List, ({String url, String referer, String owner})>((
      ref,
      key,
    ) async {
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
        // decoded cache keys. They are never a cross-account or disk cache.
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
  });
  final Alignment alignment;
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
    final fallback = PersonAvatar(name: name, size: size);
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

// Fingerprint of the 503-byte removal notice actually returned for a signature
// on 2026-12-02. This is a content match, never a size-only failure heuristic.
// Keep unknown hosts/payloads visible and bounded; this is not a security hash.
bool _removedSignature(ForumImage image, Uint8List bytes) {
  if (bytes.length != 503 ||
      !const {
        'forum.javcdn.cc',
        'i.imgur.com',
      }.contains(Uri.tryParse(image.url)?.host)) {
    return false;
  }
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return hash == 808841344;
}

class ForumImageView extends ConsumerWidget {
  const ForumImageView({
    super.key,
    required this.image,
    required this.referer,
    this.full = false,
    this.signature = false,
    this.onOpen,
    this.fit = BoxFit.contain,
  });
  final ForumImage image;
  final String referer;
  final bool full;
  final bool signature;
  final VoidCallback? onOpen;
  final BoxFit fit;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(profileProvider).asData?.value.owner ?? 'loading';
    final provider = forumImageProvider((
      url: image.url,
      referer: referer,
      owner: owner,
    ));
    final data = ref.watch(provider);
    if (signature) {
      Widget unavailable([String message = '签名图片暂不可用']) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            FLucideIcons.imageOff,
            size: 16,
            color: context.theme.colors.mutedForeground,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                color: context.theme.colors.mutedForeground,
              ),
            ),
          ),
          IconButton(
            tooltip: '重试签名图片',
            onPressed: () => ref.invalidate(provider),
            icon: const Icon(FLucideIcons.rotateCw, size: 16),
          ),
        ],
      );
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
            data: (bytes) => _removedSignature(image, bytes)
                ? unavailable('签名图片已失效')
                : Image(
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
    final color = full ? const Color(0xff111113) : context.theme.colors.muted;
    Widget child = data.when(
      loading: () => const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      error: (e, _) => Center(
        child: IconButton(
          tooltip: '图片加载失败，点击重试',
          onPressed: () => ref.invalidate(provider),
          icon: const Icon(FLucideIcons.imageOff),
        ),
      ),
      data: (bytes) => LayoutBuilder(
        builder: (context, bounds) => Image(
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
          fit: fit,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => Center(
            child: IconButton(
              tooltip: '图片无法解码，点击重试',
              onPressed: () => ref.invalidate(provider),
              icon: const Icon(FLucideIcons.imageOff),
            ),
          ),
        ),
      ),
    );
    if (!full) {
      child = AspectRatio(aspectRatio: image.aspectRatio, child: child);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(full ? 0 : 12),
      child: ColoredBox(color: color, child: child),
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
  });
  final List<ForumImage> images;
  final String referer, owner;
  final int initialIndex;
  @override
  ConsumerState<ForumImageGallery> createState() => _ForumImageGalleryState();
}

class _ForumImageGalleryState extends ConsumerState<ForumImageGallery> {
  late int index = widget.initialIndex;
  late final pages = PageController(initialPage: index);
  bool saving = false;
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final bytes = await ref.read(
        forumImageProvider((
          url: widget.images[index].url,
          referer: widget.referer,
          owner: widget.owner,
        )).future,
      );
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 1920,
        allowUpscaling: false,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null) throw const CatalogFailure('图片转换失败');
          if (!mounted ||
              ref.read(profileProvider).asData?.value.owner != widget.owner) {
            return;
          }
          await ref
              .read(platformActionsProvider)
              .saveImage(data.buffer.asUint8List());
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('图片已保存到相册')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('图片未保存，请检查图片或相册权限后重试')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> menu(Offset position) async {
    final selected = await chooseAppMenu<String>(
      context,
      label: '图片操作',
      position: position,
      items: [
        AppMenuItem(
          value: 'save',
          label: saving ? '正在保存…' : '保存图片',
          icon: FLucideIcons.download,
          enabled: !saving,
        ),
      ],
    );
    if (mounted && selected == 'save') await save();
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
      ),
      body: !sameOwner
          ? const Center(child: StatusView(message: '账号状态已变化，请返回重试'))
          : PageView.builder(
              controller: pages,
              onPageChanged: (v) => setState(() => index = v),
              itemCount: widget.images.length,
              itemBuilder: (_, i) => _ZoomForumImage(
                image: widget.images[i],
                referer: widget.referer,
                onLongPress: menu,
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
  });
  final ForumImage image;
  final String referer;
  final ValueChanged<Offset> onLongPress;
  @override
  State<_ZoomForumImage> createState() => _ZoomForumImageState();
}

class _ZoomForumImageState extends State<_ZoomForumImage> {
  final transform = TransformationController();
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: (event) => widget.onLongPress(event.globalPosition),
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
  );
}
