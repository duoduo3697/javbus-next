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

// The bundled catalog stays fixed after loading. Pages that do not show
// personal records need not rebuild when a rating, note or favorite changes.
Widget _catalogBody(
  GuestLibrary library,
  Widget Function(GuestCatalog) builder,
) {
  final catalog = library.catalog;
  return catalog == null ? _libraryBody(library, builder) : builder(catalog);
}

// Bundled posters are at most 320 px wide. All surfaces can reuse one
// decoded bitmap, including when moving from a card to its detail page.
const _posterDecodeWidth = 320;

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
          cacheWidth: _posterDecodeWidth,
          semanticLabel: '${film.title}封面',
          errorBuilder: (_, _, _) =>
              const Center(child: Icon(FLucideIcons.film)),
        ),
      ),
    ),
  );
}

class _FilmGrid extends ConsumerStatefulWidget {
  const _FilmGrid(
    this.films, {
    this.scroll = true,
    this.history,
    this.selected,
    this.onToggle,
  });
  final List<GuestFilm> films;
  final bool scroll;
  final GuestLibrary? history;
  final Set<String>? selected;
  final ValueChanged<String>? onToggle;
  @override
  ConsumerState<_FilmGrid> createState() => _FilmGridState();
}

class _FilmGridState extends ConsumerState<_FilmGrid> {
  MovieGridMetrics? _metrics;
  SliverConstraints? _viewport;
  Object? _style;
  Widget? _grid;

  @override
  void didUpdateWidget(_FilmGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scroll != widget.scroll ||
        !listEquals(oldWidget.films, widget.films)) {
      // A new result set has no scroll anchor in the previous grid.
      _viewport = null;
      _grid = null;
    }
    // History timestamps and selection can change in place.
    if (widget.history != null ||
        oldWidget.history != null ||
        widget.selected != null ||
        oldWidget.selected != null ||
        widget.onToggle != oldWidget.onToggle) {
      _grid = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final films = widget.films;
    if (films.isEmpty) {
      _metrics = null;
      return const Center(child: StatusView(message: '没有找到相关作品'));
    }
    final scroll = widget.scroll;
    final size = ref.watch(movieCardSizeProvider);
    final style = (
      movieTablet(context),
      size,
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
      Theme.of(context).textTheme.bodyMedium,
    );
    if (_style != style) {
      _style = style;
      _grid = null;
    }
    final padding = EdgeInsets.fromLTRB(16, 16, 16, scroll ? 80 : 16);
    final view = CustomScrollView(
      primary: scroll ? null : false,
      shrinkWrap: !scroll,
      physics: scroll ? null : const NeverScrollableScrollPhysics(),
      semanticChildCount: films.length,
      slivers: [
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.crossAxisExtent;
            final before = _viewport;
            _viewport = constraints;
            if (before?.crossAxisExtent == width && _grid != null) {
              return _grid!;
            }
            final previous = _metrics;
            final contents = [for (final film in films) _content(film)];
            final metrics = _metrics = MovieGridMetrics(
              context,
              width,
              size,
              contents: contents,
              ids: [for (final film in films) film.id],
              previous: previous,
            );
            final tiles = SliverPadding(
              padding: padding,
              sliver: SliverGrid.builder(
                gridDelegate: metrics.delegate,
                itemCount: films.length,
                itemBuilder: (context, index) =>
                    _card(context, films[index], contents[index]),
              ),
            );
            if (!scroll) return _grid = tiles;
            final correction = const MovieGridAnchor().correction(
              context,
              before,
              constraints,
              previous,
              metrics,
              padding,
            );
            return _grid = GridScrollCorrection(
              correction: correction,
              child: tiles,
            );
          },
        ),
      ],
    );
    return scroll ? ScrollToTop(child: view) : view;
  }

  MovieCardContent _content(GuestFilm film) {
    final time = widget.history?.historyTimes[film.id];
    return MovieCardContent(
      title: film.title,
      hasAction: widget.history != null && widget.selected == null,
      date: '${film.year}',
      tags: film.genres.take(2).toList(),
      history: time == null ? null : movieHistoryTime(time),
    );
  }

  MovieCard _card(
    BuildContext context,
    GuestFilm film,
    MovieCardContent content,
  ) {
    final history = widget.history, onToggle = widget.onToggle;
    return MovieCard(
      key: ValueKey(film.id),
      id: film.id,
      content: content,
      selected: widget.selected?.contains(film.id),
      onTap: onToggle != null
          ? () => onToggle(film.id)
          : () => context.push('/movie/${film.id}'),
      poster: Image.asset(
        film.poster,
        fit: BoxFit.cover,
        cacheWidth: _posterDecodeWidth,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => Center(
          child: Icon(
            FLucideIcons.film,
            color: context.theme.colors.mutedForeground,
          ),
        ),
      ),
      metadataAction: history == null
          ? null
          : CardActionButton(
              label: '历史操作',
              onPressed: () async {
                try {
                  await showHistoryCardMenu(
                    context,
                    onOpen: () => context.push('/movie/${film.id}'),
                    onRemove: () => history.removeHistory(id: film.id),
                  );
                } catch (_) {
                  if (context.mounted) {
                    inform(context, '删除未完成，请重试');
                  }
                }
              },
            ),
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
    child: _catalogBody(
      widget.library,
      (catalog) => TabBarView(
        controller: tabs,
        children: [
          _FilmGrid(catalog.films),
          ScrollToTop(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
              children: [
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
    final actors = catalog.actors;
    return ScrollToTop(
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 80),
        itemCount: actors.length,
        itemBuilder: (context, index) {
          final (p, count) = actors[index];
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
    child: _catalogBody(
      library,
      (catalog) => ScrollToTop(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 80),
          children: [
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
                                    cacheWidth: _posterDecodeWidth,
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
  Widget build(BuildContext context) => _catalogBody(library, (catalog) {
    final c = catalog.collections.where((c) => c.id == id).firstOrNull;
    return PageFrame(
      title: c?.title ?? '片单',
      actions: [
        if (c != null)
          ListenableBuilder(
            listenable: library,
            builder: (_, _) => _SavedButton(
              saved: library.savedCollections.contains(c.id),
              onPress: () => library.toggleSaved('collection', c.id),
            ),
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
    child: _catalogBody(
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
  Widget build(BuildContext context) => _catalogBody(library, (catalog) {
    final p = catalog.people[id];
    return PageFrame(
      title: p?.name ?? '人物资料',
      showTitle: p == null,
      actions: [
        if (p != null)
          ListenableBuilder(
            listenable: library,
            builder: (_, _) => _SavedButton(
              saved: library.savedPeople.contains(p.id),
              onPress: () => library.toggleSaved('person', p.id),
            ),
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
                  _FilmGrid(catalog.filmsForPerson(id), scroll: false),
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
          child: _catalogBody(
            widget.library,
            (catalog) => _FilmGrid(catalog.search(query.text)),
          ),
        ),
      ],
    ),
  );
}
