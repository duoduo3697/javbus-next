part of 'guest_app.dart';

class _GuestSaved extends StatelessWidget {
  const _GuestSaved(this.library, {required this.kind});
  final GuestLibrary library;
  final String kind;
  @override
  Widget build(BuildContext context) => kind == 'favorites'
      ? _GuestFavorites(library)
      : PageFrame(
          title: switch (kind) {
            'ratings' => '我的评分',
            'notes' => '观影笔记',
            'history' => '浏览历史',
            _ => '收藏',
          },
          actions: [
            if (kind == 'history') ...[
              TextButton(
                onPressed: library.history.isEmpty
                    ? null
                    : () => Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _GuestHistorySelectionPage(library),
                        ),
                      ),
                child: const Text('管理'),
              ),
              IconButton(
                tooltip: '清空历史',
                icon: const Icon(FLucideIcons.trash2),
                onPressed: () async {
                  if (!await confirm(
                    context,
                    '清空影视浏览历史？',
                    '只清理访客影视历史，其他记录保留。',
                  )) {
                    return;
                  }
                  try {
                    await library.removeHistory();
                  } catch (_) {
                    if (context.mounted) inform(context, '历史清理失败，请重试');
                  }
                },
              ),
            ],
          ],
          child: _libraryBody(library, (catalog) {
            final films = kind == 'history'
                ? library.history
                      .map(catalog.film)
                      .whereType<GuestFilm>()
                      .toList()
                : catalog.films
                      .where(
                        (f) => switch (kind) {
                          'ratings' => library.entry(f.id).rating != 0,
                          'notes' => library.entry(f.id).note.isNotEmpty,
                          _ => library.entry(f.id).favorite,
                        },
                      )
                      .toList();
            if (films.isEmpty) {
              return Center(
                child: StatusView(
                  message: switch (kind) {
                    'ratings' => '还没有评分',
                    'notes' => '还没有观影笔记',
                    'history' => '还没有浏览历史',
                    _ => '还没有收藏',
                  },
                ),
              );
            }
            if (kind == 'history') return _FilmGrid(films, history: library);
            if (kind == 'favorites') return _FilmGrid(films);
            return ScrollToTop(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 80),
                itemCount: films.length,
                itemBuilder: (context, index) {
                  final f = films[index], e = library.entry(films[index].id);
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    leading: SizedBox(width: 40, child: _Poster(f)),
                    title: Text(f.title),
                    subtitle: Text(
                      kind == 'ratings'
                          ? '${e.rating} 星'
                          : kind == 'notes'
                          ? e.note
                          : '${f.year} · ${f.genres.firstOrNull ?? '电影'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => context.push('/movie/${f.id}'),
                  );
                },
              ),
            );
          }),
        );
}

class _GuestFavorites extends StatelessWidget {
  const _GuestFavorites(this.library);
  final GuestLibrary library;
  @override
  Widget build(BuildContext context) => _libraryBody(
    library,
    (catalog) => DefaultTabController(
      length: 3,
      child: PageFrame(
        title: '收藏',
        bottom: centerTabs(['电影', '人物', '片单']),
        child: TabBarView(
          children: [
            if (catalog.films.any((f) => library.entry(f.id).favorite))
              _FilmGrid(
                catalog.films
                    .where((f) => library.entry(f.id).favorite)
                    .toList(),
              )
            else
              const Center(child: StatusView(message: '还没有收藏电影')),
            if (library.savedPeople.isEmpty)
              const Center(child: StatusView(message: '还没有收藏人物'))
            else
              ScrollToTop(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 80),
                  children: [
                    for (final p in catalog.people.values.where(
                      (p) => library.savedPeople.contains(p.id),
                    ))
                      ListTile(
                        leading: const Icon(FLucideIcons.userRound),
                        title: Text(p.name),
                        trailing: const Icon(FLucideIcons.chevronRight),
                        onTap: () => context.push('/person/${p.id}'),
                      ),
                  ],
                ),
              ),
            if (library.savedCollections.isEmpty)
              const Center(child: StatusView(message: '还没有收藏片单'))
            else
              ScrollToTop(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 80),
                  children: [
                    for (final c in catalog.collections.where(
                      (c) => library.savedCollections.contains(c.id),
                    ))
                      ListTile(
                        leading: const Icon(FLucideIcons.layers),
                        title: Text(c.title),
                        subtitle: Text('${c.films.length} 部作品'),
                        trailing: const Icon(FLucideIcons.chevronRight),
                        onTap: () => context.push('/collection/${c.id}'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _GuestMe extends ConsumerStatefulWidget {
  const _GuestMe(this.library);
  final GuestLibrary library;
  @override
  ConsumerState<_GuestMe> createState() => _GuestMeState();
}

class _GuestMeState extends ConsumerState<_GuestMe>
    with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 2, vsync: this);
  late final films = LocalFilmFilter(
    tabs,
    index: 1,
    preferences: ref.read(preferencesProvider),
    expanded: () => ref.read(supplementAvailableProvider),
  );
  GuestLibrary get library => widget.library;
  AuthRepository? auth;
  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    films.addListener(changed);
    auth = ref.read(authRepositoryProvider);
    auth?.addListener(changed);
  }

  @override
  void dispose() {
    films.dispose();
    tabs.dispose();
    auth?.removeListener(changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: '我的',
    leading: Builder(
      builder: (anchor) => IconButton(
        tooltip: '账号与设置',
        icon: const Icon(FLucideIcons.menu),
        onPressed: () async {
          final value = await showAppMenu<String>(
            context,
            anchor: anchor,
            label: '账号与设置',
            builder: (_) => AppMenuList<String>(
              onSelected: (value) => Navigator.pop(context, value),
              items: const [
                AppMenuItem(
                  value: '/me/supplement',
                  label: '补充资源',
                  icon: FLucideIcons.layers,
                  trailing: FLucideIcons.chevronRight,
                ),
              ],
            ),
          );
          if (context.mounted && value != null) context.push(value);
        },
      ),
    ),
    bottom: TabBar(
      controller: tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.center,
      onTap: films.onTap,
      tabs: [
        const Tab(text: '影册'),
        films.tab,
      ],
    ),
    child: TabBarView(
      controller: tabs,
      children: [
        _libraryBody(library, (catalog) {
          final auth = ref.read(authRepositoryProvider);
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  Icon(
                    FLucideIcons.userRound,
                    size: 44,
                    color: context.theme.colors.mutedForeground,
                  ),
                  const SizedBox(width: 16),
                  const Spacer(),
                  FButton(
                    variant: .outline,
                    onPress: () => context.push('/me/login'),
                    child: const Text('登录'),
                  ),
                ],
              ),
              if (auth?.status != null && !auth!.verified)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    '${auth.status}。当前显示访客影视资料，本地记录保留。',
                    style: TextStyle(
                      color: context.theme.colors.mutedForeground,
                      height: 1.6,
                    ),
                  ),
                ),
              const SizedBox(height: 28),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final section in [
                    (
                      '收藏',
                      '/favorites',
                      catalog.films
                              .where((f) => library.entry(f.id).favorite)
                              .length +
                          library.savedPeople.length +
                          library.savedCollections.length,
                    ),
                    (
                      '评分',
                      '/me/ratings',
                      catalog.films
                          .where((f) => library.entry(f.id).rating != 0)
                          .length,
                    ),
                    (
                      '笔记',
                      '/me/notes',
                      catalog.films
                          .where((f) => library.entry(f.id).note.isNotEmpty)
                          .length,
                    ),
                  ])
                    TextButton(
                      onPressed: () => context.push(section.$2),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Column(
                          children: [
                            Text(
                              '${section.$3}',
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(section.$1),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              Text(
                '收藏、评分和笔记仅保存在本机，不会发布到网站',
                style: TextStyle(
                  fontSize: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 24),
              if (library.history.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: StatusView(message: '还没有观影记录'),
                ),
              _setting(
                context,
                FLucideIcons.film,
                '目录管理',
                () => context.push('/me/local-media'),
              ),
              _setting(
                context,
                FLucideIcons.history,
                '浏览历史',
                () => context.push('/me/history'),
              ),
              Builder(
                builder: (anchor) => _setting(
                  anchor,
                  FLucideIcons.palette,
                  '外观',
                  () => _appearance(anchor, ref),
                ),
              ),
              _setting(
                context,
                FLucideIcons.database,
                '本地数据',
                () => context.push('/me/data'),
              ),
              _setting(
                context,
                FLucideIcons.hardDrive,
                '缓存管理',
                () => context.push('/me/cache'),
              ),
              _setting(
                context,
                FLucideIcons.info,
                '关于',
                () => context.push('/me/about'),
              ),
              if (auth?.user != null)
                _setting(context, FLucideIcons.logOut, '退出缓存账号', () async {
                  if (!await confirm(
                    context,
                    '退出当前账号？',
                    '本地收藏和草稿保留；下次可登录其他账号。',
                  )) {
                    return;
                  }
                  try {
                    final warning = await auth!.logout();
                    if (context.mounted) inform(context, warning ?? '已退出账号');
                  } catch (_) {
                    if (context.mounted) inform(context, '退出未完成，请重试');
                  }
                }),
            ],
          );
        }),
        LocalMediaPage(
          pendingOnly: films.pending,
          source: ref.watch(supplementAvailableProvider) ? films.source : null,
          onShowPending: () => films.select(true),
        ),
      ],
    ),
  );
}

Widget _setting(
  BuildContext context,
  IconData icon,
  String label,
  VoidCallback action,
) => ListTile(
  contentPadding: EdgeInsets.zero,
  leading: Icon(icon, size: 22),
  title: Text(label),
  trailing: const Icon(FLucideIcons.chevronRight, size: 18),
  onTap: action,
);

Future<void> _appearance(BuildContext context, WidgetRef ref) =>
    showAppearanceMenu(context);

class _GuestData extends StatelessWidget {
  const _GuestData(this.library);
  final GuestLibrary library;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '本地数据',
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '仅管理本机影视资料库的记录；网站账号数据、旧访客收藏、草稿和激活状态保留。',
          style: TextStyle(height: 1.7),
        ),
        const SizedBox(height: 24),
        for (final section in [
          ('清空影视收藏', 'favorites'),
          ('清空个人评分', 'ratings'),
          ('清空观影笔记', 'notes'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: AsyncButton(
              label: section.$1,
              outline: true,
              action: () async {
                if (!await confirm(
                  context,
                  '${section.$1}？',
                  '此操作仅影响访客影视记录，清理后无法恢复。',
                )) {
                  return;
                }
                await library.clearEntries(section.$2);
                if (context.mounted) inform(context, '已完成清理');
              },
            ),
          ),
        AsyncButton(
          label: '清空影视浏览历史',
          outline: true,
          action: () async {
            if (!await confirm(context, '清空影视浏览历史？', '收藏、评分和笔记保留。')) return;
            await library.removeHistory();
            if (context.mounted) inform(context, '影视历史已清空');
          },
        ),
      ],
    ),
  );
}

class _GuestHistorySelectionPage extends StatefulWidget {
  const _GuestHistorySelectionPage(this.library);
  final GuestLibrary library;
  @override
  State<_GuestHistorySelectionPage> createState() =>
      _GuestHistorySelectionPageState();
}

class _GuestHistorySelectionPageState
    extends State<_GuestHistorySelectionPage> {
  final selected = <String>{};
  bool busy = false;
  Future<void> remove() async {
    final targets = widget.library.history.where(selected.contains).toList();
    if (targets.isEmpty || busy) return;
    if (!await confirm(
      context,
      '移除 ${targets.length} 条历史？',
      '仅移除选中的访客影视历史，收藏、评分和笔记保留。',
      action: '移除',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    var done = 0;
    try {
      for (final id in targets) {
        await widget.library.removeHistory(id: id);
        selected.remove(id);
        done++;
      }
    } catch (_) {
      if (mounted) {
        inform(context, done == 0 ? '移除未完成，请重试' : '已移除 $done 条，剩余记录保留，请重试');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) {
      final catalog = widget.library.catalog;
      final films = catalog == null
          ? <GuestFilm>[]
          : widget.library.history
                .map(catalog.film)
                .whereType<GuestFilm>()
                .toList();
      selected.retainAll(widget.library.history);
      return PopScope(
        canPop: !busy,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('管理历史'),
            actions: [
              TextButton(
                onPressed: busy || films.isEmpty
                    ? null
                    : () => setState(() {
                        if (selected.length == films.length) {
                          selected.clear();
                        } else {
                          selected.addAll(films.map((f) => f.id));
                        }
                      }),
                child: Text(
                  selected.length == films.length && films.isNotEmpty
                      ? '取消全选'
                      : '全选',
                ),
              ),
            ],
          ),
          body: Column(
            children: [
              if (busy) const LinearProgressIndicator(),
              Expanded(
                child: films.isEmpty
                    ? const Center(child: Text('还没有浏览历史'))
                    : _FilmGrid(
                        films,
                        history: widget.library,
                        selected: selected,
                        onToggle: (id) {
                          if (!busy) {
                            setState(() {
                              if (!selected.remove(id)) selected.add(id);
                            });
                          }
                        },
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
                        onPressed: busy || selected.isEmpty ? null : remove,
                        style: FilledButton.styleFrom(
                          foregroundColor:
                              context.theme.colors.primaryForeground,
                          backgroundColor: context.theme.colors.primary,
                          minimumSize: const Size(84, 48),
                        ),
                        child: const Text('移除记录'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
