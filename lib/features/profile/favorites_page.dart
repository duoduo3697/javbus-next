import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../forum/forum_time.dart';
import 'profile_repository.dart';
import 'saved_images_page.dart';

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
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
              Tab(text: '演员'),
              Tab(text: '帖子'),
              Tab(text: '图片'),
            ],
          ),
        ),
        const Expanded(
          child: TabBarView(
            children: [
              _FavoriteList(kind: ContentKind.movie),
              _FavoriteList(kind: ContentKind.actress),
              _FavoriteList(kind: ContentKind.post),
              SavedImagesPage(),
            ],
          ),
        ),
      ],
    ),
  );
}

class _FavoriteList extends ConsumerStatefulWidget {
  const _FavoriteList({required this.kind});
  final ContentKind kind;
  @override
  ConsumerState<_FavoriteList> createState() => _FavoriteListState();
}

class _FavoriteListState extends ConsumerState<_FavoriteList>
    with AutomaticKeepAliveClientMixin {
  bool syncErrorHandled = false;
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    final kind = widget.kind;
    final favorites = ref.watch(favoritesProvider);
    final sync = ref.watch(loginFavoriteSyncProvider);
    final owner = ref.watch(profileProvider).asData?.value.owner ?? 'loading';
    final savedItems = ref.watch(favoriteItemsProvider(owner));
    final entries = (savedItems.value ?? [])
        .where((entry) => entry.item.kind == kind)
        .toList();
    final dates = {
      if (kind == ContentKind.post)
        for (final entry in entries)
          entry.item.id: ForumTime.parse(
            RegExp(r'^\d{4}-\d{1,2}-\d{1,2}$').hasMatch(entry.collectedAt ?? '')
                ? '${entry.collectedAt} 00:00'
                : entry.collectedAt,
          ),
    };
    final positions = {
      for (final (index, entry) in entries.indexed) entry.item.id: index,
    };
    entries.sort((a, b) {
      final firstOrder = a.recentOrder, secondOrder = b.recentOrder;
      if (firstOrder != null || secondOrder != null) {
        if (firstOrder == null) return 1;
        if (secondOrder == null) return -1;
        return firstOrder.compareTo(secondOrder);
      }
      if (kind != ContentKind.post) {
        return positions[a.item.id]!.compareTo(positions[b.item.id]!);
      }
      final first = dates[a.item.id], second = dates[b.item.id];
      if (first == null && second != null) return 1;
      if (second == null && first != null) return -1;
      final time = first == null ? 0 : second!.compareTo(first);
      return time != 0 ? time : a.item.id.compareTo(b.item.id);
    });
    final items = entries.map((entry) => entry.item).toList();
    Future<void> refresh() async {
      try {
        await ref.read(favoritesProvider.notifier).refresh(kind: kind);
        if (mounted) setState(() => syncErrorHandled = true);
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

    final list = ScrollToTop(
      child: RefreshIndicator(
        onRefresh: refresh,
        child: CustomScrollView(
          key: PageStorageKey('favorites-${kind.name}'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (sync.isLoading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('正在同步收藏…', textAlign: TextAlign.center),
                ),
              ),
            if (!syncErrorHandled && sync.asData?.value[kind] != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('同步未完成，已有内容已保留。下拉重试\n${sync.requireValue[kind]}'),
                ),
              ),
            if ((favorites.isLoading || savedItems.isLoading) &&
                !savedItems.hasValue)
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
            else if (items.isEmpty && sync.isLoading)
              const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator()),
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
                  showPostDetails: false,
                  collectedAt: entries[index].collectedAt,
                ),
              )
            else
              ItemGrid(items: items),
            if (items.isNotEmpty)
              const SliverToBoxAdapter(child: SizedBox(height: 80)),
          ],
        ),
      ),
    );
    return kind == ContentKind.post ? PostListSurface(child: list) : list;
  }
}
