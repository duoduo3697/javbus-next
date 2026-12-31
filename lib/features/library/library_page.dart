import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../shared/data/catalog.dart';
import 'movie_works_app_bar.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/filter_panel.dart';
import '../../shared/widgets/filter_summary.dart';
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
  late _LibraryTab selected;
  void changed() {
    final next = visible[controller!.index];
    if (!mounted || next == selected) return;
    setState(() {
      selected = next;
      visited.add(next);
    });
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
      selected = next[index];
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
          onSearch: () => context.push(
            selected == _LibraryTab.fc2 ? '/search?source=fc2' : '/search',
          ),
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
    if (GenreMoviesPage.worksZone(parts) != null) {
      return GenreMoviesPage(filter: filter, title: title);
    }
    // The original FC2 links omit the zone suffix.
    final fc2 =
        parts.first == 'javdb' && (parts.length == 3 || parts.last == '3');
    final bus = parts.first == 'javbus';
    final provider = fc2
        ? fc2MovieRangeProvider
        : bus
        ? movieRangeProvider
        : dbMovieRangeProvider;
    final defaultRange = bus ? MovieRange.busDefault : MovieRange.all;
    final range = ref.watch(provider);

    Future<void> select(MovieRange value) async {
      if (value == ref.read(provider)) return;
      try {
        await ref.read(provider.notifier).select(value);
      } catch (_) {
        if (context.mounted) {
          showAppFeedback(context, '影片范围未保存，请重试');
        }
      }
    }

    Future<void> edit() async {
      final result = await chooseFilterOption<MovieRange>(
        context,
        title: '资源',
        value: range,
        options: const [(MovieRange.all, '全部影片'), (MovieRange.magnet, '已有磁力')],
      );
      if (context.mounted && result != null) await select(result);
    }

    return Scaffold(
      appBar: movieWorksAppBar(
        context,
        onFilter: edit,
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
        fixedMovieRange: range,
        movieControls: FilterSummary(
          conditions: [
            if (range != defaultRange) (label: range.label, onPressed: edit),
          ],
          onReset: () => select(defaultRange),
        ),
        groupMoviesByDate:
            filter.startsWith('javbus:studio:') ||
            filter.startsWith('javbus:label:'),
        emptyMessage: emptyMessage,
      ),
    );
  }
}
