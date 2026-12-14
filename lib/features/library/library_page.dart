import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import 'genre_controller.dart';
import '../javdb/browse_page.dart';
import '../javdb/supplement_state.dart';
import 'library_filter_sheet.dart';
import '../javdb/discovery_page.dart';
import 'maker_follow_widgets.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});
  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

enum _LibraryTab { discovery, censored, fc2, anime, genres, actors }

class _LibraryPageState extends ConsumerState<LibraryPage>
    with TickerProviderStateMixin {
  TabController? controller;
  List<_LibraryTab> visible = [];
  final visited = <_LibraryTab>{};
  static const labels = ['发现', '有码', 'FC2', '动漫', '类型', '演员'];
  _LibraryTab get selected => visible[controller!.index];
  void changed() {
    if (mounted) setState(() => visited.add(selected));
  }

  @override
  void dispose() {
    controller?.removeListener(changed);
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final available = ref.watch(supplementAvailableProvider);
    final next = available
        ? _LibraryTab.values
        : [_LibraryTab.censored, _LibraryTab.genres, _LibraryTab.actors];
    if (controller == null || next.length != visible.length) {
      final previous = controller == null ? null : selected;
      controller?.removeListener(changed);
      controller?.dispose();
      visible = next;
      final index = previous == null
          ? 0
          : next.contains(previous)
          ? next.indexOf(previous)
          : next.indexOf(_LibraryTab.censored);
      controller = TabController(
        length: next.length,
        vsync: this,
        initialIndex: index,
      )..addListener(changed);
      visited.add(selected);
      if (!available) visited.removeWhere((v) => !next.contains(v));
    }
    return Column(
      children: [
        ModuleHeader(
          controller: controller,
          scrollHints: true,
          tabs: [for (final tab in visible) labels[tab.index]],
          leading: switch (selected) {
            _LibraryTab.censored => const LibraryFilterButton(
              onlyRegular: true,
            ),
            _LibraryTab.discovery => const DiscoveryFilterButton(),
            _LibraryTab.fc2 => const BrowseFilterButton(zone: 3),
            _LibraryTab.anime => const BrowseFilterButton(zone: 4),
            _ => null,
          },
          onSearch: () => context.push(switch (selected) {
            _LibraryTab.actors => '/search?kind=actress',
            _LibraryTab.fc2 => '/search?source=fc2',
            _LibraryTab.anime => '/search?source=anime',
            _ => '/search?source=regular',
          }),
        ),
        Expanded(
          child: TabBarView(
            controller: controller,
            children: [
              for (final tab in visible)
                KeyedSubtree(
                  key: ValueKey(tab),
                  child: !visited.contains(tab)
                      ? const SizedBox.shrink()
                      : switch (tab) {
                          _LibraryTab.discovery => const DiscoveryFeed(),
                          _LibraryTab.censored => const MakerLibraryFeed(
                            key: PageStorageKey('movies'),
                            onlyRegular: true,
                          ),
                          _LibraryTab.fc2 => const SupplementBrowseFeed(
                            zone: 3,
                          ),
                          _LibraryTab.anime => const SupplementBrowseFeed(
                            zone: 4,
                          ),
                          _LibraryTab.genres => const _Genres(),
                          _LibraryTab.actors => const ContentFeed(
                            key: PageStorageKey('actresses'),
                            query: FeedQuery(ContentKind.actress),
                            emptyMessage: '暂时没有演员资料',
                          ),
                        },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Genres extends ConsumerStatefulWidget {
  const _Genres();
  @override
  ConsumerState<_Genres> createState() => _GenresState();
}

class _GenresState extends ConsumerState<_Genres>
    with AutomaticKeepAliveClientMixin {
  late final GenreController genres;
  @override
  void initState() {
    super.initState();
    genres = GenreController(ref.read(catalogProvider))..refresh();
  }

  @override
  bool get wantKeepAlive => true;
  @override
  void dispose() {
    genres.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    await genres.refresh(force: true);
    if (mounted && genres.error != null && genres.items.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('类型刷新失败，已有内容已保留')));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ScrollToTop(
      child: ListenableBuilder(
        listenable: genres,
        builder: (context, _) => RefreshIndicator(
          onRefresh: refresh,
          child: CustomScrollView(
            key: const PageStorageKey('genres'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (genres.items.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 260,
                      mainAxisExtent:
                          128 *
                          math.max(
                            1,
                            MediaQuery.textScalerOf(context).scale(14) / 14,
                          ),
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                    ),
                    itemCount: genres.items.length,
                    itemBuilder: (context, index) {
                      final genre = genres.items[index];
                      return Material(
                        color: context.theme.colors.muted,
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => openGenre(context, genre),
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  FLucideIcons.shapes,
                                  size: 24,
                                  color: context.theme.colors.primary,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  genre.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 64)),
              if (genres.loading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (genres.error != null)
                SliverToBoxAdapter(
                  child: StatusView(
                    message: genres.error is CatalogFailure
                        ? (genres.error as CatalogFailure).message
                        : '类型目录加载失败',
                    action: '重试',
                    onAction: refresh,
                  ),
                )
              else if (genres.items.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: StatusView(message: '暂时没有类型')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class MovieCollectionPage extends ConsumerWidget {
  const MovieCollectionPage({
    super.key,
    required this.filter,
    this.title,
    this.emptyMessage = '该类型暂时没有影片',
  });
  final String filter;
  final String? title;
  final String emptyMessage;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      title: Text(
        title ??
            (filter.startsWith('javbus:genre:')
                ? '类型影片'
                : filter.startsWith('javbus:series:')
                ? '系列作品'
                : '厂商作品'),
      ),
    ),
    body: ContentFeed(
      key: ValueKey('collection:$filter'),
      query: FeedQuery(ContentKind.movie, filter: filter),
      fixedMovieRange: filter.startsWith('javdb:')
          ? ref.watch(fc2MovieRangeProvider)
          : null,
      movieControls: filter.startsWith('javdb:')
          ? const MovieRangeSelect(source: MovieSource.fc2)
          : null,
      groupMoviesByDate:
          filter.startsWith('javbus:studio:') ||
          filter.startsWith('javbus:label:') ||
          filter.startsWith('javbus:series:'),
      emptyMessage: emptyMessage,
    ),
  );
}
