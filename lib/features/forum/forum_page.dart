import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/feed_controller.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/filter_summary.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../profile/profile_repository.dart';
import 'forum_filter_sheet.dart';
import 'forum_panes.dart';
import 'forum_preferences.dart';
import 'post_reader.dart';

class ForumPage extends ConsumerStatefulWidget {
  const ForumPage({super.key});
  @override
  ConsumerState<ForumPage> createState() => _ForumPageState();
}

class _ForumPageState extends ConsumerState<ForumPage>
    with SingleTickerProviderStateMixin {
  late final tabs = TabController(
    length: ForumBoard.values.length,
    vsync: this,
    initialIndex: ForumBoard.values.indexOf(ref.read(forumTabProvider)),
  );
  final scrolls = [
    for (final _ in ForumBoard.values)
      ScrollController(keepScrollOffset: false),
  ];
  @override
  void initState() {
    super.initState();
    tabs.addListener(_tabChanged);
  }

  void _tabChanged() =>
      ref.read(forumTabProvider.notifier).select(ForumBoard.values[tabs.index]);
  @override
  void dispose() {
    tabs.dispose();
    for (final scroll in scrolls) {
      scroll.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final detailOnly =
        ref.watch(forumSelectionProvider(ref.watch(forumTabProvider))) !=
            null &&
        !ForumPaneLayout.splitOf(context);
    return Column(
      children: [
        Visibility(
          visible: !detailOnly,
          maintainState: true,
          child: ModuleHeader(
            tabs: const ['讨论', '互助', '建议'],
            controller: tabs,
            leading: _ForumFilterButton(
              board: ref.watch(forumTabProvider),
              scroll:
                  scrolls[ForumBoard.values.indexOf(
                    ref.watch(forumTabProvider),
                  )],
            ),
            onTabTap: (index) {
              if (!tabs.indexIsChanging && scrolls[index].hasClients) {
                scrolls[index].animateTo(
                  0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                );
              }
            },
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: tabs,
            physics: detailOnly ? const NeverScrollableScrollPhysics() : null,
            children: [
              for (final board in ForumBoard.values)
                ForumBoardView(board: board, scroll: scrolls[board.index]),
            ],
          ),
        ),
      ],
    );
  }
}

class _ForumFilterButton extends ConsumerWidget {
  const _ForumFilterButton({required this.board, required this.scroll});
  final ForumBoard board;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preference = ref.watch(forumPreferencesProvider)[board]!;
    return IconButton(
      tooltip: '筛选帖子',
      onPressed: () async {
        final value = await chooseForumFilters(context, board, preference);
        if (!context.mounted ||
            value == null ||
            value.signature == preference.signature) {
          return;
        }
        try {
          await ref
              .read(forumPreferencesProvider.notifier)
              .select(board, value);
          if (scroll.hasClients) scroll.jumpTo(0);
        } catch (_) {
          if (context.mounted) {
            showAppFeedback(context, '筛选偏好未保存，请重试');
          }
        }
      },
      icon: Semantics(
        label: '筛选帖子',
        value: '${preference.activeCount} 项条件',
        child: ExcludeSemantics(
          child: Badge(
            backgroundColor: context.theme.colors.primary,
            textColor: context.theme.colors.primaryForeground,
            isLabelVisible: preference.activeCount > 0,
            label: Text('${preference.activeCount}'),
            child: const Icon(FLucideIcons.slidersHorizontal),
          ),
        ),
      ),
    );
  }
}

class SuggestionsPage extends ConsumerStatefulWidget {
  const SuggestionsPage({super.key});
  @override
  ConsumerState<SuggestionsPage> createState() => _SuggestionsPageState();
}

class _SuggestionsPageState extends ConsumerState<SuggestionsPage> {
  final scroll = ScrollController(keepScrollOffset: false);
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final split = AppLayout.useSplit(
        context,
        bounds.maxWidth - MediaQuery.paddingOf(context).horizontal,
      );
      final detailOnly =
          ref.watch(forumSelectionProvider(ForumBoard.suggestions)) != null &&
          !split;
      return Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: detailOnly
            ? null
            : AppBar(
                title: const Text('网站建议'),
                actions: [
                  _ForumFilterButton(
                    board: ForumBoard.suggestions,
                    scroll: scroll,
                  ),
                  IconButton(
                    tooltip: '搜索',
                    onPressed: () => context.push('/search'),
                    icon: const Icon(FLucideIcons.search, semanticLabel: '搜索'),
                  ),
                ],
              ),
        body: ForumPaneLayout(
          split: split,
          child: SafeArea(
            top: detailOnly,
            bottom: false,
            child: ForumBoardView(
              board: ForumBoard.suggestions,
              scroll: scroll,
            ),
          ),
        ),
      );
    },
  );
}

class ForumBoardView extends ConsumerStatefulWidget {
  const ForumBoardView({super.key, required this.board, required this.scroll});
  final ForumBoard board;
  final ScrollController scroll;
  @override
  ConsumerState<ForumBoardView> createState() => _ForumBoardViewState();
}

class _ForumBoardViewState extends ConsumerState<ForumBoardView>
    with AutomaticKeepAliveClientMixin {
  bool expanding = false;
  CatalogItem? selectedSummary;
  GlobalKey<PostReaderState> readerKey = GlobalKey<PostReaderState>();
  @override
  bool get wantKeepAlive => true;
  Future<void> _preference(ForumPreference value) async {
    try {
      await ref
          .read(forumPreferencesProvider.notifier)
          .select(widget.board, value);
      if (widget.scroll.hasClients) widget.scroll.jumpTo(0);
    } catch (_) {
      if (mounted) {
        showAppFeedback(context, '筛选偏好未保存，请重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final selected = ref.watch(forumSelectionProvider(widget.board));
    void select(String? id) =>
        ref.read(forumSelectionProvider(widget.board).notifier).select(id);
    final preference = ref.watch(forumPreferencesProvider)[widget.board]!;
    final identity = ref.watch(profileProvider).asData?.value;
    return LayoutBuilder(
      builder: (context, constraints) {
        final split = ForumPaneLayout.splitOf(context);
        Widget list() => PostListSurface(
          child: _ForumPostList(
            key: ValueKey(
              '${widget.board.id}:${identity?.owner}:${identity?.sessionValid}',
            ),
            board: widget.board,
            preference: preference,
            scroll: widget.scroll,
            onPreference: _preference,
            selectedId: selected,
            onOpen: (item) {
              if (split) {
                setState(() {
                  if (selected != item.id) {
                    readerKey = GlobalKey<PostReaderState>();
                  }
                  selectedSummary = item;
                  select(item.id);
                });
              } else {
                context.push('/post/${item.id}', extra: item);
              }
            },
          ),
        );
        Widget detail() => PostReader(
          key: readerKey,
          id: selected!,
          summary: selectedSummary,
          showBoard: !split,
          paneActions: [
            if (split)
              IconButton(
                tooltip: '展开详情',
                icon: const Icon(FLucideIcons.maximize2, semanticLabel: '展开详情'),
                onPressed: expanding
                    ? null
                    : () async {
                        final id = selected;
                        setState(() => expanding = true);
                        try {
                          await readerKey.currentState?.saveReadingPosition();
                          if (context.mounted &&
                              ref.read(forumSelectionProvider(widget.board)) ==
                                  id) {
                            await context.push(
                              '/post/$id',
                              extra: selectedSummary,
                            );
                          }
                        } finally {
                          if (mounted) setState(() => expanding = false);
                        }
                      },
              ),
            IconButton(
              tooltip: '关闭详情',
              onPressed: () => select(null),
              icon: const Icon(FLucideIcons.x, semanticLabel: '关闭详情'),
            ),
          ],
        );
        return PopScope(
          canPop: selected == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) select(null);
          },
          child: Row(
            children: [
              Expanded(
                flex: split && selected != null ? 4 : 1,
                child: Stack(
                  children: [
                    Offstage(
                      offstage: selected != null && !split,
                      child: list(),
                    ),
                    if (selected != null && !split) detail(),
                  ],
                ),
              ),
              if (split && selected != null) ...[
                const VerticalDivider(width: 1),
                Expanded(flex: 5, child: detail()),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ForumPostList extends ConsumerStatefulWidget {
  const _ForumPostList({
    super.key,
    required this.board,
    required this.preference,
    required this.scroll,
    required this.onPreference,
    required this.onOpen,
    this.selectedId,
  });
  final ForumBoard board;
  final ForumPreference preference;
  final ScrollController scroll;
  final Future<void> Function(ForumPreference) onPreference;
  final ValueChanged<CatalogItem> onOpen;
  final String? selectedId;
  @override
  ConsumerState<_ForumPostList> createState() => _ForumPostListState();
}

class _ForumPostListState extends ConsumerState<_ForumPostList> {
  late final repository = ref.read(catalogProvider);
  late FeedController feed = _feed();
  FeedController _feed() => FeedController(
    repository,
    FeedQuery(
      ContentKind.post,
      board: widget.board,
      filter: widget.preference.filter,
      order: widget.preference.order,
      activity: widget.preference.activity,
      digestOnly: widget.preference.digestOnly,
      pollsOnly: widget.preference.pollsOnly,
    ),
  )..restore();
  late Future<ContentPage> pins = _pins();
  ContentPage? cachedPins;
  Future<void> _restorePins() async {
    if (repository is! CatalogSnapshots) return;
    final saved = await (repository as CatalogSnapshots).cachedFeed(
      FeedQuery(ContentKind.post, board: widget.board, pinnedOnly: true),
      0,
    );
    if (mounted && saved != null) setState(() => cachedPins = saved);
  }

  Future<ContentPage> _pins() => repository.fetch(
    FeedQuery(ContentKind.post, board: widget.board, pinnedOnly: true),
    0,
  );
  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_scroll);
    _restorePins();
  }

  @override
  void didUpdateWidget(_ForumPostList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preference.signature != widget.preference.signature) {
      feed.dispose();
      feed = _feed();
    }
  }

  Future<void> editFilters(ForumFilterSection section) async {
    final value = await chooseForumFilters(
      context,
      widget.board,
      widget.preference,
      section: section,
    );
    if (mounted &&
        value != null &&
        value.signature != widget.preference.signature) {
      await widget.onPreference(value);
    }
  }

  Future<void> _clearExtras() => widget.onPreference(
    widget.preference.copyWith(
      activity: ForumActivity.all,
      digestOnly: false,
      pollsOnly: false,
    ),
  );

  void _scroll() {
    if (widget.scroll.hasClients &&
        widget.scroll.position.extentAfter < 240 &&
        feed.error == null) {
      feed.loadMore();
    }
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_scroll);
    feed.dispose();
    super.dispose();
  }

  void _reloadPins() {
    final next = _pins();
    setState(() {
      pins = next;
    });
  }

  Future<void> _refresh() async {
    _reloadPins();
    await (feed.error != null ? feed.retry() : feed.refresh());
    try {
      await pins;
    } catch (_) {
      /* The announcement section owns its error. */
    }
  }

  @override
  Widget build(BuildContext context) => ScrollToTop(
    child: ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final atEnd =
            !feed.loading &&
            feed.error == null &&
            feed.nextPage == null &&
            feed.items.isNotEmpty;
        return ReadFailureBoundary(
          error: feed.loading ? null : feed.error,
          revision: feed.failureRevision,
          message: readFailureMessage(
            feed.error,
            pagination: feed.failedPagination,
          ),
          onLogin: () => context.push('/me/login'),
          child: ReadRetryScroll(
            failedPage: feed.failedPagination,
            loading: feed.loading,
            onRetry: feed.retry,
            child: EndOfListHint(
              message: atEnd ? '已经到底了' : null,
              child: PullRefresh(
                onRefresh: _refresh,
                child: CustomScrollView(
                  key: ValueKey('forum-scroll-${widget.board.id}'),
                  controller: widget.scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (widget.preference.activeCount > 0)
                      SliverToBoxAdapter(
                        child: FilterSummary(
                          onReset: () =>
                              widget.onPreference(const ForumPreference()),
                          conditions: [
                            if (widget.preference.filter != null)
                              (
                                label: widget.preference.filter!,
                                onPressed: () =>
                                    editFilters(ForumFilterSection.category),
                              ),
                            if (widget.preference.order != ForumOrder.published)
                              (
                                label: widget.preference.order.label,
                                onPressed: () =>
                                    editFilters(ForumFilterSection.order),
                              ),
                            if (widget.preference.activity != ForumActivity.all)
                              (
                                label: widget.preference.activity.label,
                                onPressed: () =>
                                    editFilters(ForumFilterSection.activity),
                              ),
                            if (widget.preference.digestOnly)
                              (
                                label: '仅看精华',
                                onPressed: () =>
                                    editFilters(ForumFilterSection.digest),
                              ),
                            if (widget.preference.pollsOnly)
                              (
                                label: '投票',
                                onPressed: () =>
                                    editFilters(ForumFilterSection.topic),
                              ),
                          ],
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: FutureBuilder<ContentPage>(
                        future: pins,
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return TextButton(
                              onPressed: _reloadPins,
                              child: const Text('置顶暂不可用，点击重试'),
                            );
                          }
                          final items =
                              (snapshot.data ?? cachedPins)?.items ?? [];
                          return ExpansionTile(
                            key: PageStorageKey('pins-${widget.board.id}'),
                            initiallyExpanded: false,
                            minTileHeight: 48,
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                            ),
                            childrenPadding: const EdgeInsets.only(bottom: 8),
                            shape: const Border(),
                            collapsedShape: const Border(),
                            leading: Icon(
                              FLucideIcons.pin,
                              size: 15,
                              color: context.theme.colors.mutedForeground,
                            ),
                            title: Text(
                              '公告与置顶${snapshot.hasData || cachedPins != null ? ' · ${items.length}' : ''}',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.theme.colors.mutedForeground,
                              ),
                            ),
                            children: [
                              for (final item in items)
                                ListTile(
                                  title: Consumer(
                                    builder: (context, ref, _) {
                                      final read = ref.watch(
                                        browsingProvider('post').select(
                                          (history) =>
                                              history.value?.contains(
                                                item.id,
                                              ) ??
                                              false,
                                        ),
                                      );
                                      final colors = context.theme.colors;
                                      return Text(
                                        item.title,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: read
                                              ? colors.mutedForeground
                                              : colors.foreground,
                                        ),
                                      );
                                    },
                                  ),
                                  trailing: const Icon(
                                    FLucideIcons.chevronRight,
                                    size: 16,
                                  ),
                                  onTap: () => widget.onOpen(item),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    SliverList.builder(
                      itemCount: feed.items.length,
                      itemBuilder: (context, index) => PostTile(
                        item: feed.items[index],
                        showBoard: false,
                        selected: feed.items[index].id == widget.selectedId,
                        onTap: () => widget.onOpen(feed.items[index]),
                      ),
                    ),
                    if (atEnd)
                      const SliverToBoxAdapter(child: SizedBox(height: 72))
                    else
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
                          child: Center(
                            child: feed.loading
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: ListProgress(strokeWidth: 2),
                                  )
                                : feed.error != null
                                ? const SizedBox.shrink()
                                : feed.items.isEmpty
                                ? StatusView(
                                    message: widget.preference.extraCount > 0
                                        ? '当前条件下没有帖子'
                                        : '这个分类暂时没有帖子',
                                    action: widget.preference.extraCount > 0
                                        ? '清除额外筛选'
                                        : null,
                                    onAction: _clearExtras,
                                  )
                                : FButton(
                                    variant: .ghost,
                                    onPress: feed.loadMore,
                                    child: const Text('加载更多'),
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
