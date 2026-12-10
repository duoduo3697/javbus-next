import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/widgets/image_decode.dart';
import '../forum/forum_images.dart';
import 'profile_repository.dart';

class AccountAvatarPreview extends ConsumerStatefulWidget {
  const AccountAvatarPreview({
    super.key,
    required this.url,
    required this.referer,
    required this.owner,
  });
  final String url, referer, owner;
  @override
  ConsumerState<AccountAvatarPreview> createState() =>
      _AccountAvatarPreviewState();
}

class _AccountAvatarPreviewState extends ConsumerState<AccountAvatarPreview> {
  final transform = TransformationController();
  void zoom(double scale) => transform.value = Matrix4.diagonal3Values(
    scale.clamp(1, 4),
    scale.clamp(1, 4),
    1,
  );
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(profileProvider).asData?.value.owner != widget.owner) {
      return Scaffold(
        appBar: AppBar(title: const Text('头像')),
        body: const Center(child: StatusView(message: '账号状态已变化，请返回重试')),
      );
    }
    final provider = forumImageProvider((
      url: widget.url,
      referer: widget.referer,
      owner: widget.owner,
    ));
    final image = ref.watch(provider);
    Widget retry(String message) => StatusView(
      message: message,
      action: '重试',
      onAction: () async {
        await ref
            .read(diskCacheProvider)
            ?.reloadImage(privateImageKey(widget.owner, widget.url));
        if (mounted) ref.invalidate(provider);
      },
    );
    return ListenableBuilder(
      listenable: transform,
      builder: (context, _) {
        final scale = transform.value.getMaxScaleOnAxis();
        return Scaffold(
          appBar: AppBar(
            title: const Text('头像'),
            actions: [
              IconButton(
                tooltip: '缩小头像',
                onPressed: scale <= 1 ? null : () => zoom(scale - .5),
                icon: const Icon(FLucideIcons.minus),
              ),
              IconButton(
                tooltip: '放大头像',
                onPressed: scale >= 4 ? null : () => zoom(scale + .5),
                icon: const Icon(FLucideIcons.plus),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                Expanded(
                  child: image.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (_, _) => Center(child: retry('头像加载失败')),
                    data: (bytes) => LayoutBuilder(
                      builder: (context, bounds) => GestureDetector(
                        onDoubleTap: () => zoom(scale > 1.01 ? 1 : 2),
                        child: InteractiveViewer(
                          transformationController: transform,
                          alignment: Alignment.center,
                          panEnabled: scale > 1.01,
                          minScale: 1,
                          maxScale: 4,
                          child: Center(
                            child: SizedBox(
                              width: math.min(360, bounds.maxWidth * .72),
                              height: bounds.maxHeight * .72,
                              child: Image(
                                image: boundedImage(MemoryImage(bytes), 640),
                                fit: BoxFit.contain,
                                semanticLabel: '账号头像原图',
                                errorBuilder: (_, _, _) => retry('头像无法解码'),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    children: [
                      TextButton(
                        onPressed: () => zoom(1),
                        child: const Text('适合屏幕'),
                      ),
                      Text(
                        '${(scale * 100).round()}%',
                        style: TextStyle(
                          fontSize: 13,
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
