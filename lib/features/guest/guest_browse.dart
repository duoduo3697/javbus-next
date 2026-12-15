part of 'guest_app.dart';

Widget _libraryBody(
  GuestLibrary library,
  Widget Function(GuestCatalog) builder,
) => ListenableBuilder(
  listenable: library,
  builder: (_, _) {
    final catalog = library.catalog;
    if (catalog != null) return builder(catalog);
    return Center(
      child: library.loading
          ? const CircularProgressIndicator()
          : const StatusView(message: '本地资料暂不可用，请返回重试'),
    );
  },
);

class _Poster extends StatelessWidget {
  const _Poster(this.film);
  final GuestFilm film;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: ColoredBox(
      color: context.theme.colors.muted,
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: Image.asset(
          film.poster,
          fit: BoxFit.cover,
          cacheWidth: 320,
          semanticLabel: '${film.title}封面',
          errorBuilder: (_, _, _) =>
              const Center(child: Icon(FLucideIcons.film)),
        ),
      ),
    ),
  );
}

class _FilmGrid extends ConsumerWidget {
  const _FilmGrid(this.films, {this.scroll = true, this.history});
  final List<GuestFilm> films;
  final bool scroll;
  final GuestLibrary? history;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (films.isEmpty) {
      return const Center(child: StatusView(message: '没有找到相关作品'));
    }
    final size = ref.watch(movieCardSizeProvider);
    final contents = [
      for (final film in films)
        MovieCardContent(
          title: film.title,
          date: '${film.year}',
          tags: film.genres.take(2).toList(),
          history: history?.historyTimes[film.id] == null
              ? null
              : movieHistoryTime(history!.historyTimes[film.id]!),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final metrics = MovieGridMetrics(
          context,
          constraints.maxWidth,
          size,
          contents: contents,
        );
        final grid = GridView.builder(
          primary: scroll ? null : false,
          shrinkWrap: !scroll,
          physics: scroll ? null : const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(16, 16, 16, scroll ? 80 : 16),
          gridDelegate: metrics.delegate,
          itemCount: films.length,
          itemBuilder: (context, index) {
            final film = films[index];
            return MovieCard(
              key: ValueKey(film.id),
              id: film.id,
              content: contents[index],
              onTap: () => context.push('/movie/${film.id}'),
              poster: Image.asset(
                film.poster,
                fit: BoxFit.cover,
                cacheWidth: 960,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    FLucideIcons.film,
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
              ),
              trailing: history == null
                  ? null
                  : IconButton(
                      tooltip: '删除这条历史',
                      icon: const Icon(FLucideIcons.x),
                      onPressed: () async {
                        try {
                          await history!.removeHistory(id: film.id);
                        } catch (_) {
                          if (context.mounted) inform(context, '删除未完成，请重试');
                        }
                      },
                    ),
            );
          },
        );
        return scroll ? ScrollToTop(child: grid) : grid;
      },
    );
  }
}

class _GuestHome extends StatefulWidget {
  const _GuestHome(this.library);
  final GuestLibrary library;
  @override
  State<_GuestHome> createState() => _GuestHomeState();
}

class _GuestHomeState extends State<_GuestHome>
    with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 3, vsync: this);
  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: '影视',
    actions: [
      Consumer(
        builder: (context, ref, _) => ref.watch(supplementAvailableProvider)
            ? TextButton(
                onPressed: () => context.push('/fc2'),
                child: const Text('FC2'),
              )
            : const SizedBox.shrink(),
      ),
      if (MediaQuery.sizeOf(context).height <= 500)
        IconButton(
          tooltip: '搜索电影、演员',
          onPressed: () => context.push('/search'),
          icon: const Icon(FLucideIcons.search),
        ),
    ],
    bottom: PreferredSize(
      preferredSize: Size.fromHeight(
        MediaQuery.sizeOf(context).height > 500 ? 108 : 48,
      ),
      child: Column(
        children: [
          if (MediaQuery.sizeOf(context).height > 500)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Semantics(
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => context.push('/search'),
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: context.theme.colors.muted,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Icon(FLucideIcons.search, size: 18),
                        const SizedBox(width: 10),
                        Text(
                          '搜索电影、演员',
                          style: TextStyle(
                            color: context.theme.colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          TabBar(
            controller: tabs,
            tabs: const [
              Tab(text: '精选'),
              Tab(text: '类型'),
              Tab(text: '演员'),
            ],
          ),
        ],
      ),
    ),
    child: _libraryBody(
      widget.library,
      (catalog) => TabBarView(
        controller: tabs,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (MediaQuery.sizeOf(context).height > 500)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: Text(
                    '值得一看',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ),
              Expanded(child: _FilmGrid(catalog.films)),
            ],
          ),
          ScrollToTop(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '按类型发现',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final genre in catalog.genres)
                      ActionChip(
                        label: Text(genre),
                        onPressed: () => context.push(
                          '/genre/${Uri.encodeComponent(genre)}',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          _PeopleList(catalog),
        ],
      ),
    ),
  );
}

class _PeopleList extends StatelessWidget {
  const _PeopleList(this.catalog);
  final GuestCatalog catalog;
  @override
  Widget build(BuildContext context) {
    final ids = catalog.films.expand((f) => f.cast).toSet().toList()
      ..sort(
        (a, b) => catalog.people[a]!.name.compareTo(catalog.people[b]!.name),
      );
    return ScrollToTop(
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 80),
        itemCount: ids.length,
        itemBuilder: (context, index) {
          final p = catalog.people[ids[index]]!;
          final count = catalog.films
              .where((f) => f.cast.contains(p.id))
              .length;
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 6,
            ),
            leading: const Icon(FLucideIcons.userRound),
            title: Text(p.name),
            subtitle: Text('本片库收录 $count 部作品'),
            trailing: const Icon(FLucideIcons.chevronRight, size: 18),
            onTap: () => context.push('/person/${p.id}'),
          );
        },
      ),
    );
  }
}

class _GuestDiscovery extends StatelessWidget {
  const _GuestDiscovery(this.library);
  final GuestLibrary library;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '发现',
    child: _libraryBody(
      library,
      (catalog) => ScrollToTop(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 80),
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 20),
              child: Text(
                '从一份片单开始',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
              ),
            ),
            for (final c in catalog.collections)
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => context.push('/collection/${c.id}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 160,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Row(
                            children: [
                              for (final id in c.films.take(3))
                                Expanded(
                                  child: Image.asset(
                                    catalog.film(id)!.poster,
                                    height: 160,
                                    fit: BoxFit.cover,
                                    cacheWidth: 320,
                                    excludeFromSemantics: true,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        c.title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        c.description,
                        style: TextStyle(
                          color: context.theme.colors.mutedForeground,
                          height: 1.6,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${c.films.length} 部作品',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _SavedButton extends StatefulWidget {
  const _SavedButton({required this.saved, required this.onPress});
  final bool saved;
  final Future<void> Function() onPress;
  @override
  State<_SavedButton> createState() => _SavedButtonState();
}

class _SavedButtonState extends State<_SavedButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: widget.saved ? '取消收藏' : '收藏',
    icon: Icon(
      widget.saved ? Icons.favorite : Icons.favorite_border,
      color: widget.saved ? context.theme.colors.primary : null,
    ),
    onPressed: busy
        ? null
        : () async {
            setState(() => busy = true);
            try {
              await widget.onPress();
            } catch (_) {
              if (context.mounted) inform(context, '收藏未保存，请重试');
            } finally {
              if (mounted) setState(() => busy = false);
            }
          },
  );
}

class _GuestCollectionPage extends StatelessWidget {
  const _GuestCollectionPage(this.library, this.id);
  final GuestLibrary library;
  final String id;
  @override
  Widget build(BuildContext context) => _libraryBody(library, (catalog) {
    final c = catalog.collections.where((c) => c.id == id).firstOrNull;
    return PageFrame(
      title: c?.title ?? '片单',
      actions: [
        if (c != null)
          _SavedButton(
            saved: library.savedCollections.contains(c.id),
            onPress: () => library.toggleSaved('collection', c.id),
          ),
      ],
      child: c == null
          ? const Center(child: StatusView(message: '片单不存在'))
          : ScrollToTop(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 80),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Text(
                      c.description,
                      style: const TextStyle(height: 1.7),
                    ),
                  ),
                  _FilmGrid(
                    c.films.map((id) => catalog.film(id)!).toList(),
                    scroll: false,
                  ),
                ],
              ),
            ),
    );
  });
}

class _GuestGenre extends StatelessWidget {
  const _GuestGenre(this.library, this.genre);
  final GuestLibrary library;
  final String genre;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: genre,
    child: _libraryBody(
      library,
      (catalog) => _FilmGrid(
        catalog.films.where((f) => f.genres.contains(genre)).toList(),
      ),
    ),
  );
}

class _GuestPersonPage extends StatelessWidget {
  const _GuestPersonPage(this.library, this.id);
  final GuestLibrary library;
  final String id;
  @override
  Widget build(BuildContext context) => _libraryBody(library, (catalog) {
    final p = catalog.people[id];
    return PageFrame(
      title: p?.name ?? '人物资料',
      actions: [
        if (p != null)
          _SavedButton(
            saved: library.savedPeople.contains(p.id),
            onPress: () => library.toggleSaved('person', p.id),
          ),
      ],
      child: p == null
          ? const Center(child: StatusView(message: '没有找到人物资料'))
          : ScrollToTop(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 80),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        const Icon(FLucideIcons.userRound, size: 36),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            p.name,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      '本片库收录作品',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  _FilmGrid(
                    catalog.films
                        .where(
                          (f) =>
                              f.cast.contains(id) || f.directors.contains(id),
                        )
                        .toList(),
                    scroll: false,
                  ),
                ],
              ),
            ),
    );
  });
}

class _GuestSearch extends StatefulWidget {
  const _GuestSearch(this.library);
  final GuestLibrary library;
  @override
  State<_GuestSearch> createState() => _GuestSearchState();
}

class _GuestSearchState extends State<_GuestSearch> {
  final query = TextEditingController();
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: '搜索',
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: query,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              labelText: '电影、演员或类型',
              prefixIcon: Icon(FLucideIcons.search),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => FocusScope.of(context).unfocus(),
          ),
        ),
        Expanded(
          child: _libraryBody(
            widget.library,
            (catalog) => _FilmGrid(catalog.search(query.text)),
          ),
        ),
      ],
    ),
  );
}
