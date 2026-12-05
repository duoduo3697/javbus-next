import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/feed_controller.dart';
import '../../shared/widgets/content_widgets.dart';
import 'forum_editor.dart';
import 'forum_preferences.dart';
import 'post_reader.dart';
import 'post_magnet_sheet.dart';
import '../profile/profile_repository.dart';

class ForumPage extends StatefulWidget {
  const ForumPage({super.key});
  @override
  State<ForumPage> createState() => _ForumPageState();
}

class _ForumPageState extends State<ForumPage>
    with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 2, vsync: this);
  final scrolls = [
    ScrollController(keepScrollOffset: false),
    ScrollController(keepScrollOffset: false),
  ];
  @override
  void dispose() {
    tabs.dispose();
    for (final scroll in scrolls) {
      scroll.dispose();
    }
    super.dispose();
  }

  void _menu() => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(FLucideIcons.messageCircle),
              title: const Text('网站建议'),
              subtitle: const Text('浏览网站建议板块'),
              trailing: const Icon(FLucideIcons.chevronRight, size: 18),
              onTap: () {
                Navigator.pop(sheetContext);
                context.push('/forum/suggestions');
              },
            ),
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Column(
    children: [
      ModuleHeader(
        tabs: const ['讨论', '互助'],
        controller: tabs,
        leading: IconButton(
          tooltip: '论坛菜单',
          onPressed: _menu,
          icon: const Icon(FLucideIcons.menu, semanticLabel: '论坛菜单'),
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
      Expanded(
        child: TabBarView(
          controller: tabs,
          children: [
            ForumBoardView(board: ForumBoard.discussion, scroll: scrolls[0]),
            ForumBoardView(board: ForumBoard.help, scroll: scrolls[1]),
          ],
        ),
      ),
    ],
  );
}

class SuggestionsPage extends StatefulWidget {
  const SuggestionsPage({super.key});
  @override
  State<SuggestionsPage> createState() => _SuggestionsPageState();
}

class _SuggestionsPageState extends State<SuggestionsPage> {
  final scroll = ScrollController(keepScrollOffset: false);
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    appBar: AppBar(
      title: const Text('网站建议'),
      actions: [
        IconButton(
          tooltip: '搜索',
          onPressed: () => context.push('/search'),
          icon: const Icon(FLucideIcons.search, semanticLabel: '搜索'),
        ),
      ],
    ),
    body: ForumBoardView(board: ForumBoard.suggestions, scroll: scroll),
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
  String? selected;
  bool expanding = false;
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
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('筛选偏好未保存，请重试')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final preference = ref.watch(forumPreferencesProvider)[widget.board]!;
    final identity = ref.watch(profileProvider).asData?.value;
    return LayoutBuilder(
      builder: (context, constraints) {
        final split = AppLayout.useSplit(context, constraints.maxWidth);
        Widget list() => Stack(
          children: [
            PostListSurface(
              child: _ForumPostList(
                key: ValueKey(
                  '${widget.board.id}:${preference.filter}:${preference.order}:${identity?.owner}:${identity?.sessionValid}',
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
                      selected = item.id;
                    });
                  } else {
                    context.push('/post/${item.id}');
                  }
                },
              ),
            ),
            Positioned(
              right: 16,
              bottom: 16,
              child: SafeArea(
                top: false,
                left: false,
                right: false,
                child: FloatingActionButton(
                  heroTag: 'post-${widget.board.id}',
                  tooltip: '发帖',
                  elevation: 0,
                  highlightElevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  onPressed: () => checkPostAccess(context, ref, widget.board),
                  child: const Icon(FLucideIcons.plus, semanticLabel: '发帖'),
                ),
              ),
            ),
          ],
        );
        Widget detail() => Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 20),
                const Expanded(child: Text('帖子详情')),
                PostMagnetButton(
                  onPressed: () => readerKey.currentState?.showMagnets(),
                ),
                FavoriteButton(id: selected!),
                if (split)
                  IconButton(
                    tooltip: '展开详情',
                    icon: const Icon(
                      FLucideIcons.maximize2,
                      semanticLabel: '展开详情',
                    ),
                    onPressed: expanding
                        ? null
                        : () async {
                            final id = selected!;
                            setState(() => expanding = true);
                            try {
                              await readerKey.currentState
                                  ?.saveReadingPosition();
                              if (context.mounted && selected == id) {
                                await context.push('/post/$id');
                              }
                            } finally {
                              if (mounted) setState(() => expanding = false);
                            }
                          },
                  ),
                IconButton(
                  tooltip: '关闭详情',
                  onPressed: () => setState(() => selected = null),
                  icon: const Icon(FLucideIcons.x, semanticLabel: '关闭详情'),
                ),
              ],
            ),
            Expanded(
              child: PostReader(key: readerKey, id: selected!),
            ),
          ],
        );
        return PopScope(
          canPop: selected == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(() => selected = null);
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

Future<T?> chooseForumOption<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  required T selected,
}) => showModalBottomSheet<T>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .7,
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final (value, label) in options)
                ListTile(
                  title: Text(label, style: const TextStyle(fontSize: 15)),
                  trailing: selected == value
                      ? Icon(
                          FLucideIcons.check,
                          color: context.theme.colors.primary,
                        )
                      : null,
                  onTap: () => Navigator.pop(context, value),
                ),
            ],
          ),
        ),
      ),
    ),
  ),
);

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
  late final feed = FeedController(
    repository,
    FeedQuery(
      ContentKind.post,
      board: widget.board,
      filter: widget.preference.filter,
      order: widget.preference.order,
    ),
  )..refresh();
  late Future<ContentPage> pins = _pins();
  Future<ContentPage> _pins() => repository.fetch(
    FeedQuery(ContentKind.post, board: widget.board, pinnedOnly: true),
    0,
  );
  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_scroll);
  }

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

  Future<void> _refresh() async {
    setState(() => pins = _pins());
    await feed.refresh();
    try {
      await pins;
    } catch (_) {
      /* The announcement section owns its error. */
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: feed,
    builder: (context, _) => RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        key: ValueKey('forum-scroll-${widget.board.id}'),
        controller: widget.scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (widget.board.filters.isNotEmpty)
                    FButton(
                      key: ValueKey('filter-${widget.board.id}'),
                      mainAxisSize: MainAxisSize.min,
                      variant: .outline,
                      suffix: const Icon(FLucideIcons.chevronDown, size: 14),
                      child: Text(
                        widget.preference.filter ??
                            (widget.board == ForumBoard.help ? '全部状态' : '全部分类'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPress: () async {
                        final value = await chooseForumOption<String>(
                          context,
                          title: widget.board == ForumBoard.help
                              ? '选择状态'
                              : '选择分类',
                          selected: widget.preference.filter ?? '',
                          options: [
                            ('', '全部'),
                            for (final filter in widget.board.filters)
                              (filter, filter),
                          ],
                        );
                        if (value != null && mounted) {
                          await widget.onPreference(
                            ForumPreference(
                              filter: value.isEmpty ? null : value,
                              order: widget.preference.order,
                            ),
                          );
                        }
                      },
                    ),
                  FButton(
                    key: ValueKey('sort-${widget.board.id}'),
                    mainAxisSize: MainAxisSize.min,
                    variant: .outline,
                    suffix: const Icon(FLucideIcons.chevronDown, size: 14),
                    child: Text(
                      widget.preference.order.label,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    onPress: () async {
                      final value = await chooseForumOption<ForumOrder>(
                        context,
                        title: '选择排序',
                        selected: widget.preference.order,
                        options: [
                          for (final order in ForumOrder.values)
                            (order, order.label),
                        ],
                      );
                      if (value != null && mounted) {
                        await widget.onPreference(
                          ForumPreference(
                            filter: widget.preference.filter,
                            order: value,
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: FutureBuilder<ContentPage>(
              future: pins,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () => setState(() => pins = _pins()),
                    child: const Text('置顶暂不可用，点击重试'),
                  );
                }
                final items = snapshot.data?.items ?? [];
                return ExpansionTile(
                  key: PageStorageKey('pins-${widget.board.id}'),
                  initiallyExpanded: false,
                  minTileHeight: 48,
                  tilePadding: const EdgeInsets.symmetric(horizontal: 18),
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  leading: Icon(
                    FLucideIcons.pin,
                    size: 15,
                    color: context.theme.colors.mutedForeground,
                  ),
                  title: Text(
                    '公告与置顶${snapshot.hasData ? ' · ${items.length}' : ''}',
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
                                    history.value?.contains(item.id) ?? false,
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
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
              child: Center(
                child: feed.loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : feed.error != null
                    ? StatusView(
                        message: feed.error is CatalogFailure
                            ? (feed.error as CatalogFailure).message
                            : '加载失败，已有内容已保留',
                        action: feed.error.toString().contains('登录')
                            ? '登录'
                            : '重试',
                        onAction: feed.error.toString().contains('登录')
                            ? () => context.push('/me/login')
                            : feed.retry,
                      )
                    : feed.items.isEmpty
                    ? StatusView(message: '这个分类暂时没有帖子')
                    : feed.nextPage == null
                    ? Text(
                        '已经到底了',
                        style: TextStyle(
                          color: context.theme.colors.mutedForeground,
                          fontSize: 12,
                        ),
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
  );
}
