import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/card_affordances.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/zoom_gallery.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../forum/forum_images.dart';
import '../forum/forum_time.dart';
import '../forum/saved_images_repository.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';

Future<void> _openSavedImages(
  BuildContext context,
  WidgetRef ref,
  String owner,
  List<SavedPostImage> images,
  int index, {
  bool menu = false,
}) async {
  try {
    final repository = ref.read(savedImagesRepositoryProvider);
    final files = await repository.files(owner, images);
    final local = [
      for (final (i, image) in images.indexed)
        ForumImage(image.url, localPath: files[i].path),
    ];
    if (!context.mounted ||
        ref.read(profileProvider).asData?.value.owner != owner) {
      return;
    }
    await Navigator.of(context, rootNavigator: true).push(
      ImagePreviewRoute(
        builder: (_) => ForumImageGallery(
          images: local,
          referer: '',
          owner: owner,
          initialIndex: index,
          postId: images.first.post.id,
          postSource: () async => images.first.post,
          showMenu: menu,
        ),
      ),
    );
  } catch (_) {
    if (context.mounted) inform(context, '图片读取失败，请重试');
  }
}

Map<String, List<SavedPostImage>> _imageGroups(List<SavedPostImage> images) {
  final groups = <String, List<SavedPostImage>>{};
  for (final image in images) {
    groups.putIfAbsent(image.post.id, () => []).add(image);
  }
  return groups;
}

class SavedImagesPage extends ConsumerWidget {
  const SavedImagesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(profileProvider).asData?.value.owner;
    if (owner == null) return const Center(child: CircularProgressIndicator());
    final saved = ref.watch(savedImagesProvider(owner));
    final groups = _imageGroups(saved.value ?? []);
    Future<void> actions(List<SavedPostImage> images) async {
      final post = images.first.post;
      final selected = await chooseAppMenu<String>(
        context,
        label: post.title,
        items: [
          AppMenuItem(
            value: 'open',
            label: '查看全部 ${images.length} 张',
            icon: FLucideIcons.images,
          ),
          const AppMenuItem(
            value: 'select',
            label: '多选图片',
            icon: FLucideIcons.listChecks,
          ),
          const AppMenuItem(
            value: 'post',
            label: '查看原帖',
            icon: FLucideIcons.messageSquare,
          ),
        ],
        footer:
            '${post.author}\n发表 ${post.published == null ? '时间未知' : ForumTime.label(post.published!)} · 收藏 ${ForumTime.label(images.first.collected.toString().split('.').first, now: ForumTime.parse(DateTime.now().toString().split('.').first))}',
      );
      if (!context.mounted ||
          ref.read(profileProvider).asData?.value.owner != owner) {
        return;
      }
      if (selected == 'open') {
        await _openSavedImages(context, ref, owner, images, 0);
      }
      if (!context.mounted) return;
      if (selected == 'post') context.push('/post/${post.id}');
      if (selected == 'select') {
        await Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            builder: (_) => _SavedImageSelectionPage(owner: owner),
          ),
        );
      }
    }

    return ScrollToTop(
      child: ColoredBox(
        color: context.theme.colors.background,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: PullRefresh(
              onRefresh: () async {
                ref.invalidate(savedImagesProvider(owner));
                await ref.read(savedImagesProvider(owner).future);
              },
              child: CustomScrollView(
                key: PageStorageKey('saved-images-$owner'),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (saved.isLoading && !saved.hasValue)
                    const SliverFillRemaining(
                      child: Center(child: ListProgress()),
                    )
                  else if (saved.hasError)
                    SliverFillRemaining(
                      child: Center(
                        child: StatusView(
                          message: '图片收藏读取失败',
                          action: '重试',
                          onAction: () =>
                              ref.invalidate(savedImagesProvider(owner)),
                        ),
                      ),
                    )
                  else if (groups.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: StatusView(message: '暂无图片收藏')),
                    )
                  else
                    for (final images in groups.values) ...[
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        sliver: SliverToBoxAdapter(
                          child: Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () => _openSavedImages(
                                    context,
                                    ref,
                                    owner,
                                    images,
                                    0,
                                  ),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minHeight: 48,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          images.first.post.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${images.length} 张图片',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: context
                                                .theme
                                                .colors
                                                .mutedForeground,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              CardActionButton(
                                label: '图片操作',
                                onPressed: () => actions(images),
                              ),
                            ],
                          ),
                        ),
                      ),
                      _SavedImageGrid(
                        owner: owner,
                        images: images,
                        limit: 6,
                        onTap: (index) => _openSavedImages(
                          context,
                          ref,
                          owner,
                          images,
                          index,
                        ),
                        onLongPress: (index) => _openSavedImages(
                          context,
                          ref,
                          owner,
                          images,
                          index,
                          menu: true,
                        ),
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 20)),
                    ],
                  const SliverToBoxAdapter(child: SizedBox(height: 80)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SavedImageGrid extends StatelessWidget {
  const _SavedImageGrid({
    required this.owner,
    required this.images,
    required this.onTap,
    this.onLongPress,
    this.limit,
    this.selected,
  });
  final String owner;
  final List<SavedPostImage> images;
  final int? limit;
  final Set<String>? selected;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onLongPress;
  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final count = limit == null
          ? images.length
          : images.length.clamp(0, limit!);
      final hasGif = images
          .take(count)
          .any((i) => i.file.toLowerCase().endsWith('.gif'));
      final painter = TextPainter(
        text: TextSpan(
          text: 'GIF',
          style: Theme.of(context).textTheme.bodyMedium
              ?.merge(const TextStyle(fontSize: 11)),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final caption = hasGif ? painter.height + 4 : 0;
      painter.dispose();
      final cell = ((constraints.crossAxisExtent - 32 - 12) / 3).clamp(
        0.0,
        double.infinity,
      );
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 6,
            mainAxisSpacing: 12,
            mainAxisExtent: cell + caption,
          ),
          delegate: SliverChildBuilderDelegate((context, index) {
            final image = images[index];
            final checked = selected?.contains(image.file);
            return Semantics(
              button: true,
              selected: checked,
              label: '查看收藏图片 ${index + 1}',
              child: GestureDetector(
                onLongPress: onLongPress == null
                    ? null
                    : () => onLongPress!(index),
                child: InkWell(
                  onTap: () => onTap(index),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            CardAffordance.posterRadius,
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _SavedImageThumbnail(
                                key: ValueKey('$owner/${image.file}'),
                                owner: owner,
                                image: image,
                              ),
                              if (checked == true)
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(
                                      CardAffordance.posterRadius,
                                    ),
                                    border: Border.all(
                                      color: context.theme.colors.primary,
                                      width: CardAffordance.selectionBorder,
                                    ),
                                  ),
                                ),
                              if (checked != null)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: CardSelectionMark(selected: checked),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (image.file.toLowerCase().endsWith('.gif'))
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'GIF',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.theme.colors.mutedForeground,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }, childCount: count),
        ),
      );
    },
  );
}

class _SavedImageThumbnail extends ConsumerStatefulWidget {
  const _SavedImageThumbnail({
    super.key,
    required this.owner,
    required this.image,
  });
  final String owner;
  final SavedPostImage image;
  @override
  ConsumerState<_SavedImageThumbnail> createState() =>
      _SavedImageThumbnailState();
}

class _SavedImageThumbnailState extends ConsumerState<_SavedImageThumbnail> {
  late final Future<File> file = ref
      .read(savedImagesRepositoryProvider)
      .file(widget.owner, widget.image);
  @override
  Widget build(BuildContext context) => FutureBuilder<File>(
    future: file,
    builder: (context, snapshot) => snapshot.hasData
        ? ForumImageView(
            image: ForumImage(
              widget.image.url,
              localPath: snapshot.data!.path,
              aspectRatio: 1,
            ),
            referer: '',
            fit: BoxFit.cover,
          )
        : snapshot.hasError
        ? Center(
            child: Icon(
              FLucideIcons.imageOff,
              color: context.theme.colors.mutedForeground,
            ),
          )
        : const Center(child: CircularProgressIndicator()),
  );
}

class _SavedImageSelectionPage extends ConsumerStatefulWidget {
  const _SavedImageSelectionPage({required this.owner});
  final String owner;
  @override
  ConsumerState<_SavedImageSelectionPage> createState() =>
      _SavedImageSelectionPageState();
}

class _SavedImageSelectionPageState
    extends ConsumerState<_SavedImageSelectionPage> {
  final selected = <String>{};
  bool busy = false;
  Future<void> remove(List<SavedPostImage> images) async {
    final choice = images.where((i) => selected.contains(i.file)).toList();
    if (choice.isEmpty || busy) return;
    if (!await confirm(
      context,
      '移除 ${choice.length} 张图片？',
      '移除图片收藏和本机保存的副本，原帖图片保留。',
      action: '移除',
    )) {
      return;
    }
    if (!mounted ||
        ref.read(profileProvider).asData?.value.owner != widget.owner) {
      return;
    }
    setState(() => busy = true);
    var done = 0;
    try {
      for (final image in choice) {
        if (!mounted ||
            ref.read(profileProvider).asData?.value.owner != widget.owner) {
          break;
        }
        await ref
            .read(savedImagesRepositoryProvider)
            .remove(widget.owner, image);
        done++;
        if (mounted) selected.remove(image.file);
      }
      if (mounted &&
          ref.read(profileProvider).asData?.value.owner == widget.owner) {
        inform(context, '已移除 $done 张图片');
      }
    } catch (_) {
      if (mounted) {
        inform(context, done == 0 ? '移除未完成，请重试' : '已移除 $done 张，剩余图片保留，请重试');
      }
    } finally {
      if (mounted) {
        ref.invalidate(savedImagesProvider(widget.owner));
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final current =
        ref.watch(profileProvider).asData?.value.owner == widget.owner;
    final saved = ref.watch(savedImagesProvider(widget.owner));
    final images = saved.asData?.value ?? <SavedPostImage>[];
    final valid = images.map((i) => i.file).toSet();
    if (saved is AsyncData<List<SavedPostImage>>) {
      selected.removeWhere((id) => !valid.contains(id));
    }
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('选择图片'),
          actions: [
            TextButton(
              onPressed: busy || !current || images.isEmpty
                  ? null
                  : () => setState(() {
                      if (selected.length == images.length) {
                        selected.clear();
                      } else {
                        selected.addAll(valid);
                      }
                    }),
              child: Text(
                selected.length == images.length && images.isNotEmpty
                    ? '取消全选'
                    : '全选',
              ),
            ),
          ],
        ),
        body: !current
            ? const Center(child: Text('账号已切换，请返回后重新选择'))
            : Column(
                children: [
                  if (busy) const LinearProgressIndicator(),
                  Expanded(
                    child: CustomScrollView(
                      slivers: [
                        if (saved.isLoading)
                          const SliverFillRemaining(
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (saved.hasError)
                          SliverFillRemaining(
                            child: Center(
                              child: StatusView(
                                message: '图片收藏读取失败',
                                action: '重试',
                                onAction: () => ref.invalidate(
                                  savedImagesProvider(widget.owner),
                                ),
                              ),
                            ),
                          )
                        else if (images.isEmpty)
                          const SliverFillRemaining(
                            child: Center(child: Text('暂无图片收藏')),
                          )
                        else
                          for (final group in _imageGroups(images).values) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  12,
                                  16,
                                  12,
                                ),
                                child: Text(
                                  group.first.post.title,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            _SavedImageGrid(
                              owner: widget.owner,
                              images: group,
                              selected: selected,
                              onTap: (index) {
                                if (busy) return;
                                setState(() {
                                  final id = group[index].file;
                                  if (!selected.remove(id)) selected.add(id);
                                });
                              },
                            ),
                          ],
                        const SliverToBoxAdapter(child: SizedBox(height: 24)),
                      ],
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text('已选 ${selected.length} 项'),
                            ),
                          ),
                          FilledButton(
                            onPressed:
                                busy ||
                                    saved.isLoading ||
                                    saved.hasError ||
                                    selected.isEmpty
                                ? null
                                : () => remove(images),
                            style: FilledButton.styleFrom(
                              foregroundColor:
                                  context.theme.colors.primaryForeground,
                              backgroundColor: context.theme.colors.primary,
                              minimumSize: const Size(84, 48),
                            ),
                            child: const Text('移出收藏'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
