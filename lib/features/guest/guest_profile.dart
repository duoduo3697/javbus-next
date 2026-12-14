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
            if (kind == 'history')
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
                    _ => '还没有收藏，去看看喜欢的电影吧',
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
                          ? '${e.rating} 星 · 我的评分'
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
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '我的影册',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text('记录自己的观影时光'),
                      ],
                    ),
                  ),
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
                '保存在本机',
                style: TextStyle(
                  fontSize: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 24),
              if (library.history.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: StatusView(message: '还没有观影记录\n从喜欢的电影开始'),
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
