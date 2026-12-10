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
import 'maker_follow_widgets.dart';
import 'library_filter_sheet.dart';

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Builder(
      builder: (context) => Column(
        children: [
          AnimatedBuilder(
            animation: DefaultTabController.of(context),
            builder: (context, _) => ModuleHeader(
              tabs: const ['影片', '类型', '演员'],
              leading: DefaultTabController.of(context).index == 0
                  ? const LibraryFilterButton()
                  : null,
              onSearch: () => context.push(
                DefaultTabController.of(context).index == 2
                    ? '/search?kind=actress'
                    : '/search',
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              children: const [
                MakerLibraryFeed(key: PageStorageKey('movies')),
                _Genres(),
                ContentFeed(
                  key: PageStorageKey('actresses'),
                  query: FeedQuery(ContentKind.actress),
                  emptyMessage: '暂时没有演员资料',
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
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

class MovieCollectionPage extends StatelessWidget {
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
  Widget build(BuildContext context) => Scaffold(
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
      groupMoviesByDate:
          filter.startsWith('javbus:studio:') ||
          filter.startsWith('javbus:label:') ||
          filter.startsWith('javbus:series:'),
      emptyMessage: emptyMessage,
    ),
  );
}
