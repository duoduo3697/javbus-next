import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../../shared/widgets/content_tag.dart';
import '../javdb/supplement_state.dart';
import '../javdb/browse_page.dart';
import '../javdb/supplement_catalog.dart';
import 'movie_search_controller.dart';
import 'movie_search_results.dart';
import 'search_filters.dart';
import 'search_overview.dart';
import 'search_session.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.initialQuery,
    this.initialMovieSource,
    this.fc2Only = false,
  });
  final String? initialQuery;
  final MovieSource? initialMovieSource;
  final bool fc2Only;
  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage>
    with SingleTickerProviderStateMixin {
  final input = TextEditingController();
  late final tabs = TabController(length: SearchTab.values.length, vsync: this);
  SearchTab current = SearchTab.overview;
  SearchSession? session;
  late SearchFilter filter;
  bool link = false;
  final visited = <SearchTab>{};
  var positions = PageStorageBucket();
  bool get merged =>
      ref.read(supplementAvailableProvider) &&
      ref.read(catalogProvider) is SupplementCatalog;
  bool get movieVisible =>
      current == SearchTab.overview || current == SearchTab.movies;
  SearchFilter get displayFilter => widget.fc2Only
      ? (type: MovieSearchType.all, range: filter.range)
      : filter;
  (String?, int)? get identity {
    final source = ref.read(supplementSessionProvider);
    return merged && source != null ? (source.owner, source.revision) : null;
  }

  (String?, int)? movieIdentity;

  @override
  void initState() {
    super.initState();
    final fc2 =
        widget.fc2Only ||
        (widget.initialMovieSource == MovieSource.fc2 && merged);
    filter = (
      type: fc2 ? MovieSearchType.fc2 : MovieSearchType.all,
      range: fc2
          ? ref.read(browseFilterProvider(3)).flags.contains('m')
                ? MovieRange.magnet
                : MovieRange.all
          : ref.read(movieRangeProvider),
    );
    final query = widget.initialQuery?.trim();
    if (query != null && query.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) submit(query, fromLink: true);
      });
    }
  }

  void select(SearchTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (current == tab) return;
    session!.activate(tab);
    setState(() {
      current = tab;
      tabs.index = tab.index;
      visited.add(tab);
    });
  }

  Future<void> submit(String value, {bool fromLink = false}) async {
    final term = value.trim();
    if (term.isEmpty || (widget.fc2Only && !merged)) return;
    input.text = term;
    FocusManager.instance.primaryFocus?.unfocus();
    final old = session;
    if (old != null && old.keyword == term && old.loading) return;
    link = fromLink;
    current = fromLink || widget.fc2Only
        ? SearchTab.movies
        : SearchTab.overview;
    tabs.index = current.index;
    positions = PageStorageBucket();
    visited
      ..clear()
      ..add(current);
    movieIdentity = identity;
    final previous = old?.lastPosts;
    old?.dispose();
    setState(() {
      session = SearchSession(
        ref.read(catalogProvider),
        term,
        filter,
        merged: merged,
        initial: current,
        previousPosts: previous,
      );
    });
    try {
      final provider = widget.fc2Only ? fc2HistoryProvider : historyProvider;
      await ref.read(provider.notifier).remember(term);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('搜索历史未保存')));
      }
    }
  }

  Future<void> edit([String? group]) async {
    final original = session;
    final showType = merged && !widget.fc2Only;
    final next = await editSearchFilter(
      context,
      displayFilter,
      showType: showType,
      group: group,
    );
    if (!mounted ||
        session != original ||
        next == null ||
        showType != (merged && !widget.fc2Only)) {
      return;
    }
    await apply(next);
  }

  Future<void> apply(SearchFilter value) async {
    final next = widget.fc2Only
        ? (type: MovieSearchType.fc2, range: value.range)
        : value;
    if (next == filter) return;
    if (!merged) {
      try {
        await ref.read(movieRangeProvider.notifier).select(next.range);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('筛选未保存，请重试')));
        }
      }
      return;
    }
    setState(() {
      filter = next;
      session?.replaceMovies(filter, merged: true);
    });
  }

  void back() {
    final active = session;
    if (active != null && !link && !widget.fc2Only) {
      if (current != SearchTab.overview) {
        select(SearchTab.overview);
        return;
      }
      setState(() {
        session = null;
        positions = PageStorageBucket();
        input.clear();
      });
      active.dispose();
      return;
    }
    Navigator.maybePop(context);
  }

  @override
  void dispose() {
    session?.dispose();
    input.dispose();
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(supplementStatusProvider);
    final extra = ref.watch(supplementAvailableProvider);
    final repo = ref.watch(catalogProvider);
    final multi = extra && repo is SupplementCatalog;
    if (session != null &&
        (session!.repository != repo || widget.fc2Only && !multi)) {
      session!.dispose();
      session = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && session == null) input.clear();
      });
    }
    final active = session;
    if (widget.fc2Only && !multi) {
      return Scaffold(
        appBar: AppBar(title: const Text('搜索')),
        body: const Center(child: StatusView(message: '当前内容暂不可用')),
      );
    }
    final range = multi || !movieVisible
        ? filter.range
        : ref.watch(movieRangeProvider);

    if (active != null &&
        (movieIdentity != identity || range != filter.range)) {
      filter = (type: multi ? filter.type : MovieSearchType.all, range: range);
      movieIdentity = identity;
      active.replaceMovies(filter, merged: multi);
    }
    if (active == null && !multi) {
      filter = (type: MovieSearchType.all, range: range);
    }
    final inResults = active != null;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final compact =
        keyboard > 0 && MediaQuery.sizeOf(context).height - keyboard < 240;
    return PopScope(
      canPop: !inResults || link || widget.fc2Only,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && mounted && session != null && !link && !widget.fc2Only) {
          back();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: Navigator.canPop(context) || inResults
              ? BackButton(onPressed: back)
              : null,
          titleSpacing: 0,
          title: FTextField(
            control: .managed(controller: input),
            autofocus: false,
            textInputAction: TextInputAction.search,
            hint: widget.fc2Only ? '搜索影片名称或识别码' : '搜索影片、演员、帖子',
            onSubmit: submit,
          ),
          actions: [
            IconButton(
              tooltip: '提交搜索',
              onPressed: () => submit(input.text),
              icon: const Icon(FLucideIcons.search),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: active == null
              ? _History(fc2Only: widget.fc2Only, onSubmit: submit)
              : Column(
                  children: [
                    if (!compact)
                      Row(
                        children: [
                          Expanded(
                            child: widget.fc2Only
                                ? const Padding(
                                    padding: EdgeInsets.only(left: 16),
                                    child: Text(
                                      'FC2 影片',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  )
                                : TabBar(
                                    controller: tabs,
                                    isScrollable: true,
                                    tabAlignment: TabAlignment.start,
                                    onTap: (i) => select(SearchTab.values[i]),
                                    tabs: [
                                      for (final tab in SearchTab.values)
                                        Tab(text: tab.label),
                                    ],
                                  ),
                          ),
                          if (current == SearchTab.movies)
                            SearchFilterButton(
                              filter: displayFilter,
                              open: edit,
                            ),
                        ],
                      ),
                    if (!compact && current == SearchTab.movies)
                      SearchFilterSummary(
                        filter: displayFilter,
                        edit: edit,
                        reset: () => apply(defaultSearchFilter),
                      ),
                    Expanded(
                      child: PageStorage(
                        bucket: positions,
                        child: IndexedStack(
                          key: ObjectKey(active),
                          index: current.index,
                          children: [
                            for (final tab in SearchTab.values)
                              TickerMode(
                                enabled: current == tab,
                                child: visited.contains(tab)
                                    ? results(active, tab)
                                    : const SizedBox.shrink(),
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

  Widget results(SearchSession active, SearchTab tab) => switch (tab) {
    SearchTab.overview => SearchOverview(session: active, select: select),
    SearchTab.movies => MovieSearchResults(
      key: ObjectKey(active.movies),
      search: active.movies,
    ),
    SearchTab.actors => SearchFeed(session: active, posts: false),
    SearchTab.posts => SearchFeed(session: active, posts: true),
  };
}

class _History extends ConsumerWidget {
  const _History({required this.fc2Only, required this.onSubmit});
  final bool fc2Only;
  final ValueChanged<String> onSubmit;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = fc2Only ? fc2HistoryProvider : historyProvider;
    final entries = ref.watch(provider);
    return ScrollToTop(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 80),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '最近搜索',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
              if (entries.isNotEmpty)
                IconButton(
                  tooltip: '清空搜索历史',
                  icon: const Icon(FLucideIcons.trash2, size: 20),
                  onPressed: () async {
                    try {
                      await ref.read(provider.notifier).clear();
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('历史清空失败，请重试')),
                        );
                      }
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (entries.isEmpty) const StatusView(message: '还没有搜索记录'),
          Wrap(
            spacing: 8,
            children: [
              for (final term in entries)
                ContentTag(label: term, onPressed: () => onSubmit(term)),
            ],
          ),
        ],
      ),
    );
  }
}
