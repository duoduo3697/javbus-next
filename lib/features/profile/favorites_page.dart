import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import 'profile_repository.dart';

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Column(
      children: [
        SizedBox(
          height:
              60 *
              (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                1,
                double.infinity,
              ),
          child: const TabBar(
            key: ValueKey('favorite-categories'),
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            tabs: [
              Tab(text: '影片'),
              Tab(text: '女优'),
              Tab(text: '帖子'),
            ],
          ),
        ),
        const Expanded(
          child: TabBarView(
            children: [
              _FavoriteList(kind: ContentKind.movie),
              _FavoriteList(kind: ContentKind.actress),
              _FavoriteList(kind: ContentKind.post),
            ],
          ),
        ),
      ],
    ),
  );
}

class _FavoriteList extends ConsumerWidget {
  const _FavoriteList({required this.kind});
  final ContentKind kind;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(favoritesProvider);
    final owner = ref.watch(profileProvider).asData?.value.owner ?? 'loading';
    final savedItems = ref.watch(favoriteItemsProvider(owner));
    final entries = (savedItems.asData?.value ?? [])
        .where((entry) => entry.item.kind == kind)
        .toList();
    final items = entries.map((entry) => entry.item).toList();
    Future<void> refresh() async {
      try {
        await ref.read(favoritesProvider.notifier).refresh(kind: kind);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e is CatalogFailure ? e.message : '收藏刷新失败，已有内容已保留'),
            ),
          );
        }
      }
    }

    final list = RefreshIndicator(
      onRefresh: refresh,
      child: CustomScrollView(
        key: PageStorageKey('favorites-${kind.name}'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (favorites.isLoading || savedItems.isLoading)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          else if (favorites.hasError || savedItems.hasError)
            SliverFillRemaining(
              child: Center(
                child: StatusView(
                  message: '无法读取本地收藏',
                  action: '重试',
                  onAction: refresh,
                ),
              ),
            )
          else if (items.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: StatusView(message: '暂无收藏')),
            )
          else if (kind == ContentKind.post)
            SliverList.builder(
              itemCount: items.length,
              itemBuilder: (context, index) => PostTile(
                item: items[index],
                collectedAt: entries[index].collectedAt,
              ),
            )
          else
            ItemGrid(items: items),
        ],
      ),
    );
    return kind == ContentKind.post ? PostListSurface(child: list) : list;
  }
}
