import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/platform_actions.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../../shared/widgets/image_retention.dart';
import '../../shared/widgets/catalog_image_provider.dart';
import '../forum/forum_images.dart';
import '../update/app_update.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';

class BrowsingPage extends StatelessWidget {
  const BrowsingPage({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: PageFrame(
      title: '浏览历史',
      bottom: centerTabs(['影片', '帖子']),
      child: const TabBarView(
        children: [
          HistoryList(kind: 'movie'),
          HistoryList(kind: 'post'),
        ],
      ),
    ),
  );
}

class HistoryList extends ConsumerWidget {
  const HistoryList({super.key, required this.kind});
  final String kind;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref
        .watch(browsingProvider(kind))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: StatusView(
              message: '历史读取失败',
              action: '重试',
              onAction: () => ref.invalidate(browsingProvider(kind)),
            ),
          ),
          data: (ids) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '最近 ${ids.length} 条',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: ids.isEmpty
                          ? null
                          : () async {
                              if (!await confirm(
                                context,
                                '清空当前历史？',
                                '仅清理${kind == 'movie' ? '影片' : '帖子'}浏览历史及对应阅读位置，收藏和草稿保留。',
                              )) {
                                return;
                              }
                              try {
                                await ref
                                    .read(localStoreProvider)
                                    .removeHistory(kind);
                                ref.invalidate(browsingProvider(kind));
                              } catch (_) {
                                if (context.mounted) {
                                  inform(context, '清理未完成，请重试');
                                }
                              }
                            },
                      child: const Text('清空本类'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ids.isEmpty
                    ? const Center(child: StatusView(message: '还没有浏览历史'))
                    : ScrollToTop(
                        child: ListView.builder(
                          key: PageStorageKey('history-$kind'),
                          padding: const EdgeInsets.only(bottom: 80),
                          itemCount: ids.length,
                          itemBuilder: (context, i) {
                            final item = ref
                                .watch(catalogSummaryProvider(ids[i]))
                                .asData
                                ?.value;
                            final remove = IconButton(
                              tooltip: '删除这条历史',
                              icon: const Icon(FLucideIcons.x, size: 18),
                              onPressed: () async {
                                try {
                                  await ref
                                      .read(localStoreProvider)
                                      .removeHistory(kind, id: ids[i]);
                                  ref.invalidate(browsingProvider(kind));
                                } catch (_) {
                                  if (context.mounted) {
                                    inform(context, '删除未完成，请重试');
                                  }
                                }
                              },
                            );
                            if (kind == 'post' && item != null) {
                              return PostTile(item: item, trailing: remove);
                            }
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                              title: Text(
                                item?.title ?? '内容不可用',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: const Text('本机浏览记录'),
                              trailing: remove,
                              onTap: item == null
                                  ? null
                                  : () => openItem(context, item),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        );
    return kind == 'post' ? PostListSurface(child: list) : list;
  }
}

final cacheBytesProvider = FutureProvider.autoDispose<int>(
  (ref) => ref.read(platformActionsProvider).cacheBytes(),
);

class CachePage extends ConsumerWidget {
  const CachePage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => PageFrame(
    title: '缓存管理',
    child: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SectionCard(
          title: '图片与临时缓存',
          children: [
            ref
                .watch(cacheBytesProvider)
                .when(
                  loading: () => const InfoRow('可清理空间', '正在读取…'),
                  error: (_, _) => const InfoRow('可清理空间', '当前平台暂不可读取'),
                  data: (bytes) => InfoRow(
                    '可清理空间',
                    bytes == 0
                        ? '0 B'
                        : '${(bytes / 1024).toStringAsFixed(1)} KB',
                  ),
                ),
            const InfoRow('清理范围', '仅图片缓存和可重新生成的临时文件；收藏、登录状态、历史和草稿均保留。'),
          ],
        ),
        AsyncButton(
          label: '清理缓存',
          action: () async {
            await ref.read(appUpdateProvider.notifier).stopForCacheClear();
            await ref.read(platformActionsProvider).clearCache();
            PaintingBinding.instance.imageCache.clear();
            ref.invalidate(catalogImageProvider);
            ref.invalidate(forumImageProvider);
            ref.invalidate(imageRetentionProvider);
            ref.invalidate(cacheBytesProvider);
            if (context.mounted) inform(context, '图片与临时缓存已清理');
          },
        ),
        const SizedBox(height: 24),
        ListTile(
          title: const Text('管理浏览历史'),
          trailing: const Icon(FLucideIcons.chevronRight),
          onTap: () => context.push('/me/history'),
        ),
        ListTile(
          title: const Text('管理草稿'),
          trailing: const Icon(FLucideIcons.chevronRight),
          onTap: () => context.push('/me/drafts'),
        ),
      ],
    ),
  );
}
