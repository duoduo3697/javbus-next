part of 'favorites_page.dart';

/// Search the same per-account snapshots as the tabs. This route never starts
/// a site search, a favorite sync, or a scan of local files.
class _FavoriteSearch extends ConsumerStatefulWidget {
  const _FavoriteSearch();
  @override
  ConsumerState<_FavoriteSearch> createState() => _FavoriteSearchState();
}

class _FavoriteSearchState extends ConsumerState<_FavoriteSearch> {
  final input = TextEditingController();
  String term = '';
  @override
  void initState() {
    super.initState();
    input.addListener(() {
      final text = favoriteSearchKey(input.text);
      if (term != text) setState(() => term = text);
    });
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(profileProvider).asData?.value.owner;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: FTextField(
          control: .managed(controller: input),
          autofocus: true,
          hint: '搜索收藏',
          textInputAction: TextInputAction.search,
          onSubmit: (_) => FocusScope.of(context).unfocus(),
        ),
        actions: [
          IconButton(
            tooltip: '搜索收藏',
            onPressed: () => FocusScope.of(context).unfocus(),
            icon: const Icon(FLucideIcons.search),
          ),
        ],
      ),
      body: term.isEmpty || owner == null
          ? const SizedBox.shrink()
          : _FavoriteHits(
              key: ValueKey((term, owner)),
              owner: owner,
              term: term,
            ),
    );
  }
}

class _FavoriteHits extends ConsumerStatefulWidget {
  const _FavoriteHits({
    super.key,
    required this.owner,
    required this.term,
    this.section,
  });
  final String owner, term;
  final String? section;
  @override
  ConsumerState<_FavoriteHits> createState() => _FavoriteHitsState();
}

class _FavoriteHitsState extends ConsumerState<_FavoriteHits>
    with _FavoritePosts<_FavoriteHits> {
  @override
  Widget build(BuildContext context) {
    final owner = widget.owner;
    if (ref.watch(profileProvider).asData?.value.owner != owner) {
      return const Center(child: Text('账号已切换，请返回收藏页'));
    }
    final term = widget.term;
    final section = widget.section;
    final all = section != null;
    final shelves = [
      for (final source in [MovieSource.regular, MovieSource.fc2])
        if (ref.watch(playlistScopeProvider(source)) case final scope?)
          ref.watch(_shelfProvider(scope)),
    ];
    final saved = ref.watch(savedImagesProvider(owner));
    final states = <AsyncValue<Object?>>[
      saved,
      for (final kind in ContentKind.values)
        ref.watch(favoriteItemsProvider((owner, kind))),
      for (final shelf in shelves) shelf.lists,
    ];
    final loading = states.any((s) => s.isLoading);
    final failure = states.any((s) => s.hasError);
    final slivers = <Widget>[];
    void add<T>(
      String title,
      List<T> hits,
      int limit,
      Widget Function(List<T>) render,
    ) {
      if (hits.isEmpty || (all && section != title)) return;
      if (!all) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (hits.length > limit)
                      TextButton(
                        onPressed: () {
                          FocusScope.of(context).unfocus();
                          Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => Scaffold(
                                appBar: AppBar(title: Text(title)),
                                body: _FavoriteHits(
                                  owner: owner,
                                  term: term,
                                  section: title,
                                ),
                              ),
                            ),
                          );
                        },
                        child: Text('查看全部 ${hits.length}'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
      slivers.add(render(all ? hits : hits.take(limit).toList()));
    }

    final lists = [
      for (final shelf in shelves)
        for (final list in shelf.byCover.values)
          if (favoriteSearchKey(list.name).contains(term)) (shelf, list),
    ];
    add(
      '片单',
      lists,
      2,
      (rows) => SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final (shelf, list) = rows[index];
          final members = shelf.members[list.id]!;
          return ListTile(
            leading: SizedBox.square(
              dimension: 54,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: FilmGroupCover([
                  for (final item in members.take(4))
                    if (item.coverUrl != null && item.pageUrl != null)
                      CatalogImage(
                        url: item.coverUrl!,
                        referer: item.pageUrl!,
                        aspectRatio: null,
                        maxDecodeWidth: 192,
                        borderRadius: BorderRadius.zero,
                      )
                    else
                      ColoredBox(
                        color: context.theme.colors.muted,
                        child: const Icon(FLucideIcons.imageOff, size: 16),
                      ),
                ]),
              ),
            ),
            title: Text(list.name),
            subtitle: Text('${members.length} 部影片'),
            trailing: const Icon(FLucideIcons.chevronRight, size: 18),
            onTap: () => shelf.openList(context, list),
          );
        },
      ),
    );
    for (final shelf in shelves) {
      final items = shelf.items
          .where((item) => shelf.matches(item, term))
          .toList();
      final title = shelf.scope.source == MovieSource.fc2
          ? 'FC2'
          : shelves.length > 1
          ? '有码'
          : '影片';
      add(
        title,
        items,
        4,
        (rows) => ItemGrid(
          items: rows,
          badges: shelf.badges,
          onOpen: (item) => shelf.open(context, item),
        ),
      );
    }
    final actors = ref.watch(
      _orderedFavoritesProvider((owner, ContentKind.actress)),
    );
    add(
      '演员',
      [
        for (final row in actors)
          if (matchesFavorite(row.item, term)) row.item,
      ],
      3,
      (rows) => ItemGrid(items: rows),
    );
    final posts = ref
        .watch(_orderedFavoritesProvider((owner, ContentKind.post)))
        .where((row) => matchesFavorite(row.item, term))
        .toList();
    add(
      '帖子',
      posts,
      2,
      (rows) => SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (_, index) {
          final row = rows[index];
          return PostTile(
            item: row.item,
            showPostDetails: false,
            collectedAt: row.collectedAt,
            onTap: () => _openPost(row.item),
          );
        },
      ),
    );
    final groups = savedImageGroups(saved.value ?? []);
    add(
      '图片',
      groups.values
          .where((g) => favoriteSearchKey(g.first.post.title).contains(term))
          .toList(),
      1,
      (rows) => SliverMainAxisGroup(
        slivers: [
          for (final images in rows) ...[
            SliverToBoxAdapter(
              child: ListTile(
                title: Text(images.first.post.title),
                subtitle: Text('${images.length} 张图片'),
                onTap: () => openSavedImages(context, ref, owner, images, 0),
              ),
            ),
            SavedImageGrid(
              owner: owner,
              images: images,
              limit: 3,
              onTap: (index) =>
                  openSavedImages(context, ref, owner, images, index),
            ),
          ],
        ],
      ),
    );
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (failure)
          SliverToBoxAdapter(
            child: StatusView(
              message: '部分收藏读取失败',
              action: '重试',
              onAction: () {
                if (saved.hasError) ref.invalidate(savedImagesProvider(owner));
                for (final kind in ContentKind.values) {
                  final provider = favoriteItemsProvider((owner, kind));
                  if (ref.read(provider).hasError) ref.invalidate(provider);
                }
                for (final shelf in shelves) {
                  if (shelf.lists.hasError) {
                    ref.invalidate(playlistsProvider(shelf.scope));
                  }
                }
              },
            ),
          ),
        ...slivers,
        if (loading)
          const SliverToBoxAdapter(child: Center(child: ListProgress()))
        else if (slivers.isEmpty && !failure)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: StatusView(message: '没有找到相关收藏')),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 32)),
      ],
    );
  }
}
