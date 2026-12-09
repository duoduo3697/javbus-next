import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../forum/forum_images.dart';
import '../forum/forum_time.dart';
import '../forum/saved_images_repository.dart';
import 'profile_repository.dart';

class SavedImagesPage extends ConsumerWidget {
  const SavedImagesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(profileProvider).asData?.value.owner;
    if (owner == null) return const Center(child: CircularProgressIndicator());
    final saved = ref.watch(savedImagesProvider(owner));
    final groups = <String, List<SavedPostImage>>{};
    for (final image in saved.asData?.value ?? <SavedPostImage>[]) {
      groups.putIfAbsent(image.post.id, () => []).add(image);
    }
    Future<void> open(
      List<SavedPostImage> images,
      int index, {
      bool menu = false,
    }) async {
      final repository = ref.read(savedImagesRepositoryProvider);
      final local = [
        for (final image in images)
          ForumImage(
            image.url,
            localPath: (await repository.file(owner, image)).path,
          ),
      ];
      if (!context.mounted ||
          ref.read(profileProvider).asData?.value.owner != owner) {
        return;
      }
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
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
    }

    return PostListSurface(
      child: ScrollToTop(
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(savedImagesProvider(owner));
            await ref.read(savedImagesProvider(owner).future);
          },
          child: CustomScrollView(
            key: PageStorageKey('saved-images-$owner'),
            physics: const AlwaysScrollableScrollPhysics(),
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
                SliverList.list(
                  children: [
                    for (final images in groups.values)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: context.theme.colors.background,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                images.first.post.title,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                images.first.post.author,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: context.theme.colors.mutedForeground,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '发表 ${images.first.post.published == null ? '时间未知' : ForumTime.label(images.first.post.published!)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.theme.colors.mutedForeground,
                                ),
                              ),
                              Text(
                                '收藏 ${ForumTime.label(images.first.collected.toString().split('.').first, now: ForumTime.parse(DateTime.now().toString().split('.').first))}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.theme.colors.mutedForeground,
                                ),
                              ),
                              const SizedBox(height: 12),
                              GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                padding: EdgeInsets.zero,
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 3,
                                      crossAxisSpacing: 6,
                                      mainAxisSpacing: 6,
                                    ),
                                itemCount: images.length > 6
                                    ? 6
                                    : images.length,
                                itemBuilder: (context, index) => Semantics(
                                  button: true,
                                  excludeSemantics: true,
                                  onTap: () => open(images, index),
                                  onLongPress: () =>
                                      open(images, index, menu: true),
                                  label: '查看收藏图片 ${index + 1}',
                                  child: GestureDetector(
                                    onLongPress: () =>
                                        open(images, index, menu: true),
                                    child: InkWell(
                                      onTap: () => open(images, index),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          FutureBuilder(
                                            future: ref
                                                .read(
                                                  savedImagesRepositoryProvider,
                                                )
                                                .file(owner, images[index]),
                                            builder: (context, snapshot) =>
                                                snapshot.hasData
                                                ? ForumImageView(
                                                    image: ForumImage(
                                                      images[index].url,
                                                      localPath:
                                                          snapshot.data!.path,
                                                      aspectRatio: 1,
                                                    ),
                                                    referer: '',
                                                    fit: BoxFit.cover,
                                                  )
                                                : const Center(
                                                    child:
                                                        CircularProgressIndicator(),
                                                  ),
                                          ),
                                          if (images[index].file.endsWith(
                                            '.gif',
                                          ))
                                            const Positioned(
                                              left: 6,
                                              bottom: 6,
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: Color(0xaa111113),
                                                  borderRadius:
                                                      BorderRadius.all(
                                                        Radius.circular(4),
                                                      ),
                                                ),
                                                child: Padding(
                                                  padding: EdgeInsets.symmetric(
                                                    horizontal: 5,
                                                    vertical: 2,
                                                  ),
                                                  child: Text(
                                                    'GIF',
                                                    style: TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 11,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          if (index == 5 && images.length > 6)
                                            Center(
                                              child: DecoratedBox(
                                                decoration: const BoxDecoration(
                                                  color: Color(0xbb111113),
                                                ),
                                                child: Padding(
                                                  padding: const EdgeInsets.all(
                                                    8,
                                                  ),
                                                  child: Text(
                                                    '+${images.length - 6}',
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed: () => context.push(
                                    '/post/${images.first.post.id}',
                                  ),
                                  child: const Text('查看原帖'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        ),
      ),
    );
  }
}
