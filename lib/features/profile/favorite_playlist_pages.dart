part of 'favorites_page.dart';

/// Project lists onto the current favorites. Unavailable records are never
/// displayed or silently deleted during a refresh or a partial load.
final _shelfProvider = Provider.autoDispose.family((
  Ref ref,
  PlaylistScope scope,
) {
  final rows = ref.watch(
    _favoriteRowsProvider((scope.owner, ContentKind.movie, scope.source)),
  );
  final lists = ref.watch(playlistsProvider(scope));
  return _Shelf(scope, rows.items, rows.duplicates, rows.badges, lists);
});

class _Shelf {
  _Shelf(this.scope, this.items, this.duplicates, this.badges, this.lists) {
    final all = lists.value ?? const [];
    if (all.isEmpty) return;
    final owners = {
      for (final list in all)
        for (final id in list.members) id: list,
    };
    final loose = <CatalogItem>[];
    for (final item in items) {
      final list = owners[favoriteMovieKey(item)];
      if (list == null) {
        loose.add(item);
      } else {
        (members[list.id] ??= []).add(item);
      }
    }
    for (final list in all) {
      final movies = members[list.id];
      if (movies == null) continue;
      covers[movies.first.id] = (title: list.name, members: movies);
      byCover[movies.first.id] = list;
    }
    visible = [
      for (final cover in covers.values) cover.members.first,
      ...loose,
    ];
  }
  final PlaylistScope scope;
  final List<CatalogItem> items;
  final Map<String, List<CatalogItem>> duplicates;
  final Map<String, String> badges;
  final AsyncValue<List<FavoritePlaylist>> lists;
  final members = <String, List<CatalogItem>>{};
  final covers = <String, MovieGroup>{};
  final byCover = <String, FavoritePlaylist>{};
  late List<CatalogItem> visible = items;

  bool matches(CatalogItem item, String term) =>
      duplicates[item.id]?.any((e) => matchesFavorite(e, term)) ??
      matchesFavorite(item, term);

  void open(BuildContext context, CatalogItem item) {
    final records = duplicates[item.id];
    if (records == null) {
      openItem(context, item);
    } else {
      _showFavoriteRecords(context, records);
    }
  }

  void openList(BuildContext context, FavoritePlaylist list) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => _PlaylistPage(scope: scope, id: list.id),
      ),
    );
  }
}

Widget _shelfGrid(
  BuildContext context,
  WidgetRef ref,
  _Shelf shelf, {
  FavoritePlaylist? current,
}) {
  final actions = _PlaylistActions(context, ref, shelf);
  return ItemGrid(
    resizeAnchor: const MovieGridAnchor(),
    items: current == null
        ? shelf.visible
        : shelf.members[current.id] ?? const [],
    groups: current == null ? shelf.covers : const {},
    badges: shelf.badges,
    onOpen: (item) {
      final list = current == null ? shelf.byCover[item.id] : null;
      if (list == null) {
        shelf.open(context, item);
      } else {
        shelf.openList(context, list);
      }
    },
    onManage: shelf.lists.asData == null
        ? null
        : (item) {
            final list = current == null ? shelf.byCover[item.id] : null;
            if (list != null) {
              actions.manage(list);
            } else {
              actions.movie(item, current);
            }
          },
  );
}

class _PlaylistActions {
  _PlaylistActions(this.context, this.ref, this.shelf);
  final BuildContext context;
  final WidgetRef ref;
  final _Shelf shelf;
  bool get valid =>
      context.mounted &&
      ref.read(playlistScopeProvider(shelf.scope.source)) == shelf.scope;
  Future<String?> _name([String initial = '']) => showDialog<String>(
    context: context,
    builder: (_) => FilmGroupNameDialog(initial: initial, pictures: false),
  );
  Future<void> _save(
    FavoritePlaylist? previous,
    String name,
    Set<String> members,
  ) async {
    if (!context.mounted || !valid) return;
    final feedback = AppFeedbackTarget(context);
    try {
      await ref
          .read(playlistsProvider(shelf.scope).notifier)
          .save(previous: previous, name: name, members: members);
      if (!context.mounted || !valid) return;
      if (members.isEmpty && context.widget is _PlaylistPage) {
        Navigator.pop(context);
      } else {
        feedback.show(
          members.isEmpty ? '片单已解散' : '片单已保存',
          kind: AppFeedbackKind.success,
        );
      }
    } catch (e) {
      feedback.show(e is CatalogFailure ? e.message : '片单未能保存，请重试');
    }
  }

  Future<void> edit({FavoritePlaylist? list, CatalogItem? initial}) async {
    final selected = await Navigator.of(context, rootNavigator: true)
        .push<Set<String>>(
          MaterialPageRoute(
            builder: (_) => _PlaylistEditor(
              scope: shelf.scope,
              list: list,
              initial: initial,
            ),
          ),
        );
    if (!valid || selected == null) return;
    final name = list?.name ?? await _name();
    if (name == null || !valid) return;
    await _save(list, name, selected);
  }

  Future<void> manage(FavoritePlaylist list) async {
    final action = await chooseAppMenu<String>(
      context,
      label: list.name,
      items: const [
        AppMenuItem(
          value: 'edit',
          label: '编辑成员',
          icon: FLucideIcons.listChecks,
        ),
        AppMenuItem(value: 'rename', label: '重命名', icon: FLucideIcons.pencil),
        AppMenuItem(
          value: 'remove',
          label: '解散片单',
          icon: FLucideIcons.layers,
          destructive: true,
        ),
      ],
    );
    if (!context.mounted || !valid) return;
    if (action == 'edit') return edit(list: list);
    if (action == 'rename') {
      final name = await _name(list.name);
      if (name != null) await _save(list, name, list.members);
    }
    if (action == 'remove') await _dissolve(list);
  }

  Future<void> _dissolve(FavoritePlaylist list) async {
    if (await confirm(
      context,
      '解散「${list.name}」？',
      '影片将回到收藏列表，保留全部收藏记录。',
      action: '解散',
    )) {
      await _save(list, list.name, {});
    }
  }

  Future<void> movie(CatalogItem item, FavoritePlaylist? current) async {
    final action = await chooseAppMenu<String>(
      context,
      label: item.displayTitle,
      items: [
        if (current == null) ...[
          const AppMenuItem(
            value: 'new',
            label: '新建片单',
            icon: FLucideIcons.folderPlus,
          ),
          if (shelf.byCover.isNotEmpty)
            const AppMenuItem(
              value: 'add',
              label: '加入片单',
              icon: FLucideIcons.folderInput,
            ),
        ] else
          const AppMenuItem(
            value: 'remove',
            label: '移出片单',
            icon: FLucideIcons.folderMinus,
          ),
      ],
    );
    if (!context.mounted || !valid) return;
    if (action == 'new') return edit(initial: item);
    final key = favoriteMovieKey(item);
    if (action == 'add') {
      final list = await chooseAppMenu<FavoritePlaylist>(
        context,
        label: '加入片单',
        items: [
          for (final e in shelf.byCover.values)
            AppMenuItem(value: e, label: e.name),
        ],
      );
      if (list != null) await _save(list, list.name, {...list.members, key});
    }
    if (action == 'remove' && current != null) {
      if (shelf.members[current.id]?.length == 1) return _dissolve(current);
      await _save(current, current.name, {...current.members}..remove(key));
    }
  }
}

class _PlaylistPage extends ConsumerWidget {
  const _PlaylistPage({required this.scope, required this.id});
  final PlaylistScope scope;
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(playlistScopeProvider(scope.source)) != scope) {
      return _changedAccount();
    }
    final shelf = ref.watch(_shelfProvider(scope));
    final list = shelf.lists.value?.where((e) => e.id == id).firstOrNull;
    final count = shelf.members[id]?.length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(list?.name ?? '片单'),
        actions: [
          if (list != null)
            IconButton(
              tooltip: '管理片单',
              icon: const Icon(FLucideIcons.ellipsis),
              onPressed: () =>
                  _PlaylistActions(context, ref, shelf).manage(list),
            ),
        ],
      ),
      body: list == null || count == 0
          ? const Center(child: Text('暂无可显示的收藏影片'))
          : CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text(
                      '$count 部影片',
                      style: TextStyle(
                        color: context.theme.colors.mutedForeground,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
                _shelfGrid(context, ref, shelf, current: list),
              ],
            ),
    );
  }
}

Widget _changedAccount() => Scaffold(
  appBar: AppBar(),
  body: const Center(child: Text('账号已切换，请返回收藏页')),
);

class _PlaylistEditor extends ConsumerStatefulWidget {
  const _PlaylistEditor({required this.scope, this.list, this.initial});
  final PlaylistScope scope;
  final FavoritePlaylist? list;
  final CatalogItem? initial;
  @override
  ConsumerState<_PlaylistEditor> createState() => _PlaylistEditorState();
}

class _PlaylistEditorState extends ConsumerState<_PlaylistEditor> {
  late final selected = <String>{
    ...?widget.list?.members,
    if (widget.initial != null) favoriteMovieKey(widget.initial!),
  };
  String query = '';
  @override
  Widget build(BuildContext context) {
    final scope = widget.scope;
    if (ref.watch(playlistScopeProvider(scope.source)) != scope) {
      return _changedAccount();
    }
    final shelf = ref.watch(_shelfProvider(scope));
    final blocked = {
      for (final list in shelf.lists.value ?? const <FavoritePlaylist>[])
        if (list.id != widget.list?.id) ...list.members,
    };
    final available = shelf.items
        .where((item) => !blocked.contains(favoriteMovieKey(item)))
        .toList();
    final items = query.isEmpty
        ? available
        : available.where((item) => shelf.matches(item, query)).toList();
    final count = available
        .where((e) => selected.contains(favoriteMovieKey(e)))
        .length;
    return Scaffold(
      appBar: AppBar(title: Text(widget.list == null ? '选择影片' : '编辑成员')),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: FTextField(
                        hint: '搜索片名或番号',
                        control: .managed(
                          onChange: (value) => setState(
                            () => query = favoriteSearchKey(value.text),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text(
                          available.isEmpty ? '暂无可加入的影片' : '没有找到相关影片',
                        ),
                      ),
                    )
                  else
                    ItemGrid(
                      items: items,
                      isSelected: (item) =>
                          selected.contains(favoriteMovieKey(item)),
                      onOpen: (item) => setState(() {
                        final id = favoriteMovieKey(item);
                        if (!selected.remove(id)) selected.add(id);
                      }),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Expanded(child: Text('已选 $count 项')),
                  FilledButton(
                    style: filmGroupActionStyle(context),
                    onPressed: count == 0
                        ? null
                        : () => Navigator.pop(context, selected),
                    child: Text(widget.list == null ? '下一步' : '保存'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
