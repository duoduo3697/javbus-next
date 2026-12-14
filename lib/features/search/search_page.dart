import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/app_menu.dart';
import '../forum/forum_read_repository.dart';
import '../profile/profile_repository.dart';
import '../javdb/supplement_state.dart';
import '../javdb/browse_page.dart';
import '../javdb/supplement_catalog.dart';
import 'movie_search_controller.dart';
import 'movie_search_results.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.initialKind = ContentKind.movie,
    this.initialQuery,
    this.initialMovieSource,
    this.fc2Only = false,
  });
  final ContentKind initialKind;
  final String? initialQuery;
  final MovieSource? initialMovieSource;
  final bool fc2Only;
  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final input = TextEditingController();
  late SearchScope scope;
  String? keyword;
  int submission = 0;
  late ContentKind libraryKind;
  late MovieSearchType movieType;
  late MovieRange range;

  @override
  void initState() {
    super.initState();
    libraryKind = widget.initialKind;
    movieType = widget.fc2Only
        ? MovieSearchType.fc2
        : switch (widget.initialMovieSource) {
            MovieSource.fc2 => MovieSearchType.fc2,
            MovieSource.anime => MovieSearchType.anime,
            _ => MovieSearchType.all,
          };
    range =
        movieType == MovieSearchType.fc2 || movieType == MovieSearchType.anime
        ? ref
                  .read(
                    browseFilterProvider(
                      movieType == MovieSearchType.fc2 ? 3 : 4,
                    ),
                  )
                  .flags
                  .contains('m')
              ? MovieRange.magnet
              : MovieRange.all
        : ref.read(movieRangeProvider);
    scope = ref.read(preferencesProvider).getString('search.scope') == 'forum'
        ? SearchScope.forum
        : SearchScope.library;
    if (widget.fc2Only) scope = SearchScope.library;
    if (widget.initialQuery?.trim().isNotEmpty == true) {
      scope = SearchScope.library;
      libraryKind = ContentKind.movie;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) submit(widget.initialQuery!);
      });
    }
  }

  String scopeLabel(SearchScope value) =>
      value == SearchScope.library ? '片源库' : '论坛';

  Future<void> selectScope(SearchScope value) async {
    if (scope == value) return;
    setState(() => scope = value);
    final search = keyword == null ? null : submit(keyword!);
    try {
      await ref.read(preferencesProvider).setString('search.scope', value.name);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('搜索范围偏好未保存')));
      }
    }
    if (search != null) await search;
  }

  Future<void> submit(String value) async {
    final term = value.trim();
    if (term.isEmpty) return;
    input.text = term;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      keyword = term;
      submission++;
    });
    try {
      await ref.read(historyProvider.notifier).remember(scope, term);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('搜索历史未保存')));
      }
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final extra = ref.watch(supplementAvailableProvider);
    if (widget.fc2Only && !extra) {
      return Scaffold(
        appBar: AppBar(title: const Text('搜索')),
        body: const Center(child: StatusView(message: '当前内容暂不可用')),
      );
    }
    ref.watch(supplementStatusProvider);
    final supplemental = ref.read(supplementSessionProvider);
    final selectedType = extra ? movieType : MovieSearchType.censored;
    final merged = extra && ref.watch(catalogProvider) is SupplementCatalog;
    final history = ref.watch(historyProvider)[scope]!;
    final realForum = ref.watch(forumReadRepositoryProvider) != null;
    final owner = ref.watch(profileProvider).asData?.value.owner;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: FTextField(
          control: .managed(controller: input),
          autofocus: false,
          textInputAction: TextInputAction.search,
          hint: scope == SearchScope.library
              ? libraryKind == ContentKind.actress
                    ? '搜索演员姓名'
                    : '搜索影片名称或识别码'
              : '搜索讨论、互助和网站建议',
          onSubmit: submit,
          prefixBuilder: widget.fc2Only
              ? null
              : (context, _, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!widget.fc2Only)
                      AppMenuSelect<SearchScope>(
                        label: '选择搜索范围',
                        value: scope,
                        outlined: false,
                        options: [
                          for (final value in SearchScope.values)
                            (value, scopeLabel(value)),
                        ],
                        onChanged: selectScope,
                      ),
                    SizedBox(
                      height: 20,
                      child: VerticalDivider(
                        width: 1,
                        color: context.theme.colors.border,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
        ),
        actions: [
          IconButton(
            tooltip: '提交搜索',
            onPressed: () => submit(input.text),
            icon: const Icon(FLucideIcons.search, semanticLabel: '提交搜索'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (scope == SearchScope.library)
            DefaultTabController(
              length: widget.fc2Only ? 1 : 2,
              initialIndex: libraryKind == ContentKind.movie ? 0 : 1,
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: [
                    SizedBox(
                      width:
                          64 + MediaQuery.textScalerOf(context).scale(32) * 2,
                      child: TabBar(
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        onTap: (index) {
                          FocusManager.instance.primaryFocus?.unfocus();
                          setState(
                            () => libraryKind = index == 0
                                ? ContentKind.movie
                                : ContentKind.actress,
                          );
                        },
                        tabs: [
                          const Tab(text: '影片'),
                          if (!widget.fc2Only) const Tab(text: '演员'),
                        ],
                      ),
                    ),
                    if (libraryKind == ContentKind.movie)
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (extra && !widget.fc2Only)
                            AppMenuSelect<MovieSearchType>(
                              label: '影片范围',
                              value: selectedType,
                              outlined: false,
                              options: [
                                for (final entry in movieSearchLabels.entries)
                                  (entry.key, entry.value),
                              ],
                              onChanged: (value) =>
                                  setState(() => movieType = value),
                            ),
                          if (keyword != null)
                            MovieRangeSelect(
                              compact: true,
                              value: merged ? range : null,
                              onChanged: !merged
                                  ? null
                                  : (value) => setState(() => range = value),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: keyword == null
                ? ScrollToTop(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 80),
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                '最近搜索',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (history.isNotEmpty)
                              IconButton(
                                tooltip: '清空当前搜索历史',
                                icon: const Icon(
                                  FLucideIcons.trash2,
                                  size: 20,
                                  semanticLabel: '清空当前搜索历史',
                                ),
                                onPressed: () async {
                                  try {
                                    await ref
                                        .read(historyProvider.notifier)
                                        .clear(scope);
                                  } catch (_) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text('历史清空失败，请重试'),
                                            ),
                                          );
                                    }
                                  }
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (history.isEmpty)
                          const StatusView(message: '还没有搜索记录'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 0,
                          children: [
                            for (final term in history)
                              ContentTag(
                                label: term,
                                onPressed: () => submit(term),
                              ),
                          ],
                        ),
                      ],
                    ),
                  )
                : scope == SearchScope.library
                ? _LibrarySearchResults(
                    key: ValueKey(
                      'library:$owner:${supplemental?.owner}:${supplemental?.revision}:$keyword:$submission:${selectedType.name}:$range:$merged',
                    ),
                    keyword: keyword!,
                    kind: libraryKind,
                    type: selectedType,
                    range: range,
                    merged: merged,
                  )
                : ContentFeed(
                    key: ValueKey(
                      scope == SearchScope.forum && realForum
                          ? 'forum-search:$owner'
                          : '${scope.name}:$keyword:$submission',
                    ),
                    submission: submission,
                    query: FeedQuery(
                      scope == SearchScope.library
                          ? ContentKind.movie
                          : ContentKind.post,
                      keyword: keyword!,
                      order: ForumOrder.updated,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _LibrarySearchResults extends StatefulWidget {
  const _LibrarySearchResults({
    super.key,
    required this.keyword,
    required this.kind,
    required this.type,
    required this.merged,
    required this.range,
  });
  final String keyword;
  final ContentKind kind;
  final MovieSearchType type;
  final bool merged;
  final MovieRange range;
  @override
  State<_LibrarySearchResults> createState() => _LibrarySearchResultsState();
}

class _LibrarySearchResultsState extends State<_LibrarySearchResults> {
  final visited = <ContentKind>{};
  @override
  Widget build(BuildContext context) {
    visited.add(widget.kind);
    const kinds = [ContentKind.movie, ContentKind.actress];
    return IndexedStack(
      index: kinds.indexOf(widget.kind),
      children: [
        for (final kind in kinds)
          TickerMode(
            enabled: kind == widget.kind,
            child: visited.contains(kind)
                ? kind == ContentKind.movie && widget.merged
                      ? MovieSearchResults(
                          key: PageStorageKey((widget.key, kind)),
                          keyword: widget.keyword,
                          type: widget.type,
                          range: widget.range,
                        )
                      : ContentFeed(
                          key: PageStorageKey((widget.key, kind)),
                          query: FeedQuery(kind, keyword: widget.keyword),
                          movieControls: const SizedBox.shrink(),
                          emptyMessage: kind == ContentKind.actress
                              ? '没有找到相关演员'
                              : '这里还没有内容\n试试其他关键词吧',
                        )
                : const SizedBox.shrink(),
          ),
      ],
    );
  }
}
