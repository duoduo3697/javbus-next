import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import '../javdb/browse_page.dart';
import 'genre_movies_page.dart';
import '../../shared/state/app_state.dart';
import '../javdb/supplement_state.dart';
import 'library_filter_sheet.dart';
import '../javdb/discovery_page.dart';
import '../javdb/actor_browse_page.dart';
import 'maker_follow_widgets.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});
  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

enum _LibraryTab { discovery, censored, fc2, actors }

class _LibraryPageState extends ConsumerState<LibraryPage>
    with TickerProviderStateMixin {
  TabController? controller;
  List<_LibraryTab> visible = [];
  final visited = <_LibraryTab>{};
  static const labels = ['发现', '有码', 'FC2', '演员'];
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
        : [_LibraryTab.censored, _LibraryTab.actors];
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
            _LibraryTab.actors when available =>
              const ActorBrowseFilterButton(),
            _ => null,
          },
          onSearch: () => context.push(switch (selected) {
            _LibraryTab.actors => '/search?kind=actress',
            _LibraryTab.fc2 => '/search?source=fc2',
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
                          _LibraryTab.actors => const ActorBrowsePage(),
                        },
                ),
            ],
          ),
        ),
      ],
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
  Widget build(BuildContext context, WidgetRef ref) {
    final parts = filter.split(':');
    if (parts.length == 4 &&
        parts[0] == 'javdb' &&
        parts[3] == '0' &&
        const ['maker', 'series'].contains(parts[1])) {
      return GenreMoviesPage(filter: filter, title: title);
    }
    final fc2 = parts.length != 4 || parts[3] == '3';
    return Scaffold(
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
            ? ref.watch(fc2 ? fc2MovieRangeProvider : movieRangeProvider)
            : null,
        movieControls: filter.startsWith('javdb:')
            ? MovieRangeSelect(
                source: fc2 ? MovieSource.fc2 : MovieSource.regular,
              )
            : null,
        groupMoviesByDate:
            filter.startsWith('javbus:studio:') ||
            filter.startsWith('javbus:label:') ||
            filter.startsWith('javbus:series:'),
        emptyMessage: emptyMessage,
      ),
    );
  }
}
