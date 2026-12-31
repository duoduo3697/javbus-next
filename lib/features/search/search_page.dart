import '../../shared/widgets/app_feedback.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../../shared/widgets/content_tag.dart';
import '../javdb/supplement_state.dart';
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
  late bool usingMergedSearch;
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
    tabs.addListener(() {
      if (session != null &&
          current.index != tabs.index &&
          !tabs.indexIsChanging) {
        select(SearchTab.values[tabs.index]);
      }
    });
    usingMergedSearch = merged;
    filter = initialFilter(usingMergedSearch);
    final query = widget.initialQuery?.trim();
    if (query != null && query.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) submit(query, fromLink: true);
      });
    }
  }

  SearchFilter initialFilter(bool multi) {
    final fc2 =
        widget.fc2Only ||
        (widget.initialMovieSource == MovieSource.fc2 && multi);
    return (
      type: fc2 ? MovieSearchType.fc2 : MovieSearchType.all,
      range: ref.read(
        fc2
            ? fc2MovieRangeProvider
            : multi
            ? dbMovieRangeProvider
            : movieRangeProvider,
      ),
    );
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
        showAppFeedback(context, '搜索历史未保存');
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
      defaultRange: merged ? MovieRange.all : MovieRange.busDefault,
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
          showAppFeedback(context, '筛选未保存，请重试');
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
    if (usingMergedSearch != multi) {
      usingMergedSearch = multi;
      filter = initialFilter(multi);
    }
    final defaultRange = multi ? MovieRange.all : MovieRange.busDefault;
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
                              defaultRange: defaultRange,
                              open: edit,
                            ),
                        ],
                      ),
                    if (!compact && current == SearchTab.movies)
                      SearchFilterSummary(
                        filter: displayFilter,
                        defaultRange: defaultRange,
                        edit: edit,
                        reset: () => apply(defaultSearchFilter(defaultRange)),
                      ),
                    Expanded(
                      child: PageStorage(
                        bucket: positions,
                        child: widget.fc2Only
                            ? results(active, SearchTab.movies)
                            // An in-flight tab animation retains its old children.
                            // Replacing the movie lane must detach those listeners.
                            : TabBarView(
                                key: ObjectKey(active.movies),
                                controller: tabs,
                                children: [
                                  for (final tab in SearchTab.values)
                                    KeyedSubtree(
                                      key: ValueKey(tab),
                                      child:
                                          !link ||
                                              visited.contains(tab) ||
                                              tab == SearchTab.movies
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

class _History extends ConsumerStatefulWidget {
  const _History({required this.fc2Only, required this.onSubmit});
  final bool fc2Only;
  final ValueChanged<String> onSubmit;
  @override
  ConsumerState<_History> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<_History> {
  static const limit = 8;
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final provider = widget.fc2Only ? fc2HistoryProvider : historyProvider;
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
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                    visualDensity: VisualDensity.standard,
                  ),
                  tooltip: '清空搜索历史',
                  icon: Icon(
                    FLucideIcons.trash2,
                    size: 18,
                    color: context.theme.colors.mutedForeground,
                  ),
                  onPressed: () async {
                    try {
                      await ref.read(provider.notifier).clear();
                      if (mounted && expanded) setState(() => expanded = false);
                    } catch (_) {
                      if (context.mounted) {
                        showAppFeedback(context, '历史清空失败，请重试');
                      }
                    }
                  },
                ),
              if (entries.length > limit) ...[
                Container(
                  width: 1,
                  height: 14,
                  color: context.theme.colors.mutedForeground.withValues(
                    alpha: .42,
                  ),
                ),
                Semantics(
                  expanded: expanded,
                  child: IconButton(
                    key: const ValueKey('history-toggle'),
                    tooltip: expanded ? '收起搜索历史' : '展开全部搜索历史',
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      visualDensity: VisualDensity.standard,
                    ),
                    icon: Icon(
                      expanded
                          ? FLucideIcons.chevronUp
                          : FLucideIcons.chevronDown,
                      size: 18,
                      color: context.theme.colors.mutedForeground,
                    ),
                    onPressed: () => setState(() => expanded = !expanded),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          if (entries.isEmpty) const StatusView(message: '还没有搜索记录'),
          Wrap(
            spacing: 8,
            children: [
              for (final term in expanded ? entries : entries.take(limit))
                ContentTag(label: term, onPressed: () => widget.onSubmit(term)),
            ],
          ),
        ],
      ),
    );
  }
}
