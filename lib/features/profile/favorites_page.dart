import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/movie_sources.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/film_group.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/app_panel.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../auth/auth_repository.dart';
import '../forum/forum_read_repository.dart';
import '../forum/forum_time.dart';
import '../javdb/supplement_favorites.dart';
import '../javdb/supplement_state.dart';
import '../forum/saved_images_repository.dart';
import 'favorite_filters.dart';
import 'favorite_playlists.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'saved_images_page.dart';

part 'favorite_playlist_pages.dart';
part 'favorite_search.dart';

class FavoritesPage extends ConsumerStatefulWidget {
  const FavoritesPage({super.key});
  @override
  ConsumerState<FavoritesPage> createState() => _FavoritesPageState();
}

enum _FavoriteTab { movies, fc2, actors, posts, images }

class _FavoritesPageState extends ConsumerState<FavoritesPage>
    with TickerProviderStateMixin {
  TabController? controller;
  List<_FavoriteTab> visible = [];
  final visited = <_FavoriteTab>{};
  _FavoriteTab get selected => visible[controller!.index];
  void changed() {
    // TabBar and TabBarView follow the controller themselves after first use.
    if (mounted && !visited.contains(selected)) {
      setState(() => visited.add(selected));
    }
  }

  @override
  void dispose() {
    controller?.removeListener(changed);
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final available = ref.watch(supplementAvailableProvider);
    final next = available
        ? _FavoriteTab.values
        : [
            _FavoriteTab.movies,
            _FavoriteTab.actors,
            _FavoriteTab.posts,
            _FavoriteTab.images,
          ];
    if (controller == null || visible.length != next.length) {
      final previous = controller == null ? null : selected;
      controller?.removeListener(changed);
      controller?.dispose();
      visible = next;
      controller = TabController(
        length: next.length,
        vsync: this,
        initialIndex: previous != null && next.contains(previous)
            ? next.indexOf(previous)
            : 0,
      )..addListener(changed);
      visited.add(selected);
      visited.removeWhere((tab) => !next.contains(tab));
    }
    return Column(
      children: [
        ModuleHeader(
          tabsKey: const ValueKey('favorite-categories'),
          controller: controller,
          scrollHints: true,
          compactFavoriteTabs: true,
          onSearch: () => Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute<void>(builder: (_) => const _FavoriteSearch()),
          ),
          tabs: [
            for (final tab in visible)
              switch (tab) {
                _FavoriteTab.movies => available ? '有码' : '影片',
                _FavoriteTab.fc2 => 'FC2',
                _FavoriteTab.actors => '演员',
                _FavoriteTab.posts => '帖子',
                _FavoriteTab.images => '图片',
              },
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: controller,
            children: [
              for (final tab in visible)
                KeyedSubtree(
                  key: ValueKey(tab),
                  child: !visited.contains(tab)
                      ? const SizedBox.shrink()
                      : switch (tab) {
                          _FavoriteTab.movies => const _FavoriteList(
                            kind: ContentKind.movie,
                            source: MovieSource.regular,
                          ),
                          _FavoriteTab.fc2 => const _FavoriteList(
                            kind: ContentKind.movie,
                            source: MovieSource.fc2,
                          ),
                          _FavoriteTab.actors => const _FavoriteList(
                            kind: ContentKind.actress,
                          ),
                          _FavoriteTab.posts => const _FavoriteList(
                            kind: ContentKind.post,
                          ),
                          _FavoriteTab.images => const SavedImagesPage(),
                        },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// Both movie tabs share one sorted snapshot. A sync notice, a pending
// removal or a theme change must not sort and group the saved items again.
final _orderedFavoritesProvider = Provider.autoDispose.family((
  Ref ref,
  (String, ContentKind) scope,
) {
  final kind = scope.$2;
  final saved = ref.watch(
    favoriteItemsProvider(scope).select((state) => state.value),
  );
  final entries = (saved ?? const [])
      .where(
        (entry) =>
            entry.item.kind == kind && !isRemovedOnlineContent(entry.item),
      )
      .toList();
  if (entries.length < 2 ||
      (kind != ContentKind.post &&
          !entries.any((entry) => entry.recentOrder != null))) {
    return entries;
  }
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
    if (kind != ContentKind.post)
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
  return entries;
});

final _favoriteRowsProvider = Provider.autoDispose.family((
  Ref ref,
  (String, ContentKind, MovieSource?) scope,
) {
  final (owner, kind, source) = scope;
  final entries = ref.watch(_orderedFavoritesProvider((owner, kind)));
  final items = <CatalogItem>[];
  final duplicates = <String, List<CatalogItem>>{};
  final badges = <String, String>{};
  var needsClassification = false;
  if (kind == ContentKind.movie) {
    final visible = entries
        .map((entry) => entry.item)
        .where((item) => item.resolvedMovieSource == source);
    final groups = groupFavoriteMovies(visible);
    for (final records in groups.values) {
      final first = records.first;
      items.add(first);
      if (records.length > 1) {
        duplicates[first.id] = records;
        badges[first.id] = '${records.length} 条收藏';
      }
      if (source == MovieSource.regular && !needsClassification) {
        needsClassification = records.any(
          (item) =>
              item.id.startsWith('javdb:movie:') && item.movieSource == null,
        );
      }
    }
  } else {
    items.addAll(entries.map((entry) => entry.item));
  }
  return (
    entries: entries,
    items: items,
    duplicates: duplicates,
    badges: badges,
    needsClassification: needsClassification,
  );
});

mixin _FavoritePosts<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final removing = <String>{};

  Future<void> _openPost(CatalogItem item) async {
    final auth = ref.read(authRepositoryProvider);
    final owner = ref.read(profileProvider).asData?.value.owner;
    final revision = auth?.revision;
    final id = item.id;
    if (removing.contains(id)) return;
    bool stillSaved() =>
        auth != null &&
        auth.verified &&
        auth.revision == revision &&
        auth.user?.owner == owner &&
        ref.read(profileProvider).asData?.value.owner == owner &&
        ref.read(favoritesProvider).asData?.value.contains(id) == true;
    final result = await context.push<FavoritePostResult>(
      '/post/$id?from=favorites',
    );
    if (!mounted || result != FavoritePostResult.unavailable || !stillSaved()) {
      return;
    }
    final confirmed = await confirm(
      context,
      '取消收藏？',
      '原帖可能已被删除或正在审核。取消后可能无法重新收藏。',
      action: '取消收藏',
      cancel: '保留收藏',
    );
    if (!mounted || !confirmed || !stillSaved() || removing.contains(id)) {
      return;
    }
    setState(() => removing.add(id));
    final feedback = AppFeedbackTarget(context);
    try {
      await ref
          .read(favoritesProvider.notifier)
          .toggle(id, item: item, value: false);
    } catch (e) {
      if (mounted && auth?.revision == revision) {
        feedback.show(e is CatalogFailure ? e.message : '取消结果未确认，请下拉同步帖子收藏');
      }
    } finally {
      if (mounted) setState(() => removing.remove(id));
    }
  }
}

class _FavoriteList extends ConsumerStatefulWidget {
  const _FavoriteList({required this.kind, this.source});
  final ContentKind kind;
  final MovieSource? source;
  @override
  ConsumerState<_FavoriteList> createState() => _FavoriteListState();
}

class _FavoriteListState extends ConsumerState<_FavoriteList>
    with AutomaticKeepAliveClientMixin, _FavoritePosts<_FavoriteList> {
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
    final savedItems = ref.watch(favoriteItemsProvider((owner, kind)));
    final rows = ref.watch(_favoriteRowsProvider((owner, kind, widget.source)));
    final items = rows.items;
    final source = widget.source;
    final scope = source == null
        ? null
        : ref.watch(playlistScopeProvider(source));
    final shelf = scope == null ? null : ref.watch(_shelfProvider(scope));
    Future<void> refresh() async {
      try {
        await Future.wait([
          ref.read(favoritesProvider.notifier).refresh(kind: kind),
          if (kind == ContentKind.movie &&
              ref.read(supplementAvailableProvider))
            ref.read(supplementSavedProvider.notifier).refresh(),
          if (kind == ContentKind.actress &&
              ref.read(supplementAvailableProvider))
            ref.read(supplementActorsProvider.notifier).refresh(),
        ]);
        if (mounted) setState(() => syncErrorHandled = true);
      } catch (e) {
        if (context.mounted) {
          showAppFeedback(
            context,
            e is CatalogFailure ? e.message : '收藏刷新失败，已有内容已保留',
          );
        }
      }
    }

    final list = ScrollToTop(
      child: ReadFailureBoundary(
        error: favorites.isLoading || savedItems.isLoading
            ? null
            : favorites.error ?? savedItems.error,
        message: '收藏读取失败，请下拉重试',
        child: PullRefresh(
          onRefresh: () async {
            if (scope != null && shelf?.lists.hasError == true) {
              ref.invalidate(playlistsProvider(scope));
            }
            if (favorites.hasError || savedItems.hasError) {
              ref.invalidate(favoritesProvider);
              ref.invalidate(favoriteItemsProvider((owner, kind)));
            } else {
              await refresh();
            }
          },
          child: CustomScrollView(
            key: PageStorageKey(
              widget.source == null || widget.source == MovieSource.regular
                  ? 'favorites-${kind.name}'
                  : 'favorites-${widget.source!.name}',
            ),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (rows.needsClassification)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('部分旧收藏待归类，下拉同步更新', textAlign: TextAlign.center),
                  ),
                ),
              if (!syncErrorHandled && sync.asData?.value[kind] != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: ReadFailureNotice(
                      error: sync.requireValue[kind]!,
                      message: '收藏同步未完成，下拉重试',
                    ),
                  ),
                ),
              if ((favorites.isLoading || savedItems.isLoading) &&
                  !savedItems.hasValue)
                const SliverFillRemaining(child: Center(child: ListProgress()))
              else if (favorites.hasError || savedItems.hasError)
                SliverFillRemaining(
                  child: Center(child: const SizedBox.shrink()),
                )
              else if (items.isEmpty && sync.isLoading)
                const SliverFillRemaining(child: Center(child: ListProgress()))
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
                    onTap: () => _openPost(items[index]),
                    trailing: removing.contains(items[index].id)
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              semanticsLabel: '正在取消收藏',
                            ),
                          )
                        : null,
                    collectedAt: rows.entries[index].collectedAt,
                  ),
                )
              else if (shelf != null) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${items.length} 部影片',
                            style: TextStyle(
                              fontSize: 13,
                              color: context.theme.colors.mutedForeground,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: shelf.lists.asData == null
                              ? null
                              : () => _PlaylistActions(
                                  context,
                                  ref,
                                  shelf,
                                ).edit(),
                          icon: const Icon(FLucideIcons.folderPlus, size: 18),
                          label: const Text('新建片单'),
                        ),
                      ],
                    ),
                  ),
                ),
                if (shelf.lists.hasError)
                  SliverToBoxAdapter(
                    child: StatusView(
                      message: '片单读取失败',
                      action: '重试',
                      onAction: () =>
                          ref.invalidate(playlistsProvider(shelf.scope)),
                    ),
                  ),
                _shelfGrid(context, ref, shelf),
              ] else
                ItemGrid(items: items),
              if (items.isNotEmpty)
                const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        ),
      ),
    );
    return kind == ContentKind.post ? PostListSurface(child: list) : list;
  }
}

void _showFavoriteRecords(BuildContext context, List<CatalogItem> records) {
  showAppPanel<void>(
    context,
    builder: (sheet) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPanelHeader(title: '收藏记录', onClose: () => Navigator.pop(sheet)),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '各条记录独立保存与取消。',
                    style: TextStyle(
                      fontSize: 13,
                      color: sheet.theme.colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final item in records)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        item.id.startsWith('javdb:') ? '想看' : '片源库收藏',
                      ),
                      subtitle: Text(item.movieCode ?? ''),
                      trailing: FavoriteButton(id: item.id, item: item),
                      onTap: () {
                        Navigator.pop(sheet);
                        openItem(context, item, sources: MovieSources(records));
                      },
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
