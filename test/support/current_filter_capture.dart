// Visual inventory only: production pages/panels, fictional data, no site access.
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/app/scroll_behavior.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/features/library/library_filter_sheet.dart';
import 'package:jnext/features/library/library_page.dart';
import 'package:jnext/features/library/genre_movies_page.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/features/library/movie_resources.dart';
import 'package:jnext/features/library/maker_follows.dart';
import 'package:jnext/features/javdb/browse_page.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/discovery_page.dart';
import 'package:jnext/features/javdb/discovery_filter.dart';
import 'package:jnext/features/javdb/supplement_session.dart';
import 'package:jnext/features/javdb/javdb_api.dart';
import 'package:jnext/features/javdb/javdb_models.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/actor_browse_page.dart';
import 'package:jnext/features/javdb/weekly_recommendations.dart';
import 'package:jnext/features/local_media/local_media_tab.dart';
import 'package:jnext/features/search/search_page.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/forum_filter_sheet.dart';
import 'package:jnext/features/forum/post_reader.dart';

import '../support.dart';
import 'filter_a_summary_prototype.dart'
    show SummaryPreviewCatalog, summaryPosterIds;
import 'filter_c_prototype.dart' show previewGenres, filterPreviewCases;

class CaptureSession extends SupplementSession {
  CaptureSession() {
    available = true;
  }
  @override
  String get owner => 'javdb:user:900001';
  @override
  Future<T> read<T>(Future<T> Function(JavdbApi) request) =>
      Future.error(const CatalogFailure('采集夹具不访问站点'));
}

class CaptureProfile extends ProfileController {
  @override
  Future<ProfileState> build() async => const ProfileState(
    'javbus:user:900001',
    {'name': '样例账号', 'sessionValid': true},
  );
}

class CaptureMakers extends MakerFollowsController {
  @override
  Future<MakerFollows> build() async => MakerFollows(
    entries: {
      for (var i = 0; i < 4; i++)
        'javbus:studio:sample$i': MakerEntry(
          CatalogVendor(
            id: 'javbus:studio:sample$i',
            name: '制作商${['甲', '乙', '丙', '丁'][i]}',
          ),
          followed: true,
        ),
      for (var i = 0; i < 3; i++)
        'javbus:series:sample$i': MakerEntry(
          CatalogVendor(
            id: 'javbus:series:sample$i',
            name: '系列${['甲', '乙', '丙'][i]}',
          ),
          followed: true,
        ),
    },
  );
}

const captureMovie = CatalogItem(
  id: 'javbus:movie:sample',
  kind: ContentKind.movie,
  title: '样例影片',
  subtitle: '',
  body: '',
);

class CaptureBase extends TestCatalogRepository {
  @override
  Future<List<CatalogGenre>> fetchGenres() async => [
    for (var i = 0; i < previewGenres.length; i++)
      CatalogGenre(
        id: 'javbus:genre:tag$i',
        name: previewGenres[i],
        group: '分类',
      ),
  ];
  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) async => const [
    MovieResource(
      name: '样例资源',
      magnet: 'magnet:?xt=urn:btih:0123456789012345678901234567890123456789',
      tags: ['高清', '字幕'],
    ),
  ];
}

class CaptureCatalog extends SupplementCatalog {
  CaptureCatalog(super.base, super.session, super.store);
  final samples = SummaryPreviewCatalog();
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async =>
      query.filter?.startsWith('javdb:browse:') == true
      ? samples.fetch(query, page)
      : const ContentPage([], null);
  @override
  Future<List<BrowseTagGroup>> fetchBrowseTags(int zone) async => [
    BrowseTagGroup('year', '年份', {
      for (var y = 2026; y >= 2020; y--) '$y': '$y 年',
    }),
    BrowseTagGroup('month', '月份', {for (var m = 1; m <= 12; m++) '$m': '$m 月'}),
    BrowseTagGroup('tag', '分类', {
      for (var i = 0; i < previewGenres.length; i++) 'tag$i': previewGenres[i],
    }),
  ];
  @override
  Future<List<CatalogGenre>> fetchGenres() => base.fetchGenres();
  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) =>
      base.fetchResources(movie);
  @override
  Future<RecommendationPeriodsPage> fetchRecommendationPeriods({
    int page = 1,
  }) async => RecommendationPeriodsPage([
    for (var i = 0; i < 3; i++)
      RecommendationPeriod(100 - i, DateTime(2026, 12, 18 - i * 7)),
  ], null);
}

class CaptureForum implements ForumReadRepository {
  static final uri = Uri.parse(
    'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=900001&page=1',
  );
  static const item = CatalogItem(
    id: 'javbus:post:900001',
    kind: ContentKind.post,
    title: '样例讨论主题',
    subtitle: '',
    body: '这是用于查看当前界面的虚构正文。',
    authorId: '900001',
    board: ForumBoard.discussion,
  );
  @override
  CatalogItem? find(String id) => item;
  @override
  Future<ContentPage> fetch(FeedQuery q, int p, {Uri? pageUrl}) async =>
      const ContentPage([], null);
  @override
  Future<ForumCommentPage> comments(
    String id,
    String pid,
    Uri pageUrl, {
    CancelToken? cancelToken,
  }) async => const ForumCommentPage([]);
  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) async => ForumThreadPage(
    item,
    [
      ForumReply(
        pageUri: uri,
        id: '900001',
        author: '样例作者',
        authorId: '900001',
        body: '这是用于查看当前界面的虚构正文。',
        floor: 1,
      ),
    ],
    uri: uri,
    authorOnly: Uri.parse(
      'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=900001&page=1&authorid=900001',
    ),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.jnext.filterprototype/review');
  Future<void> show(Map args) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final id = args['scene'] as String? ?? 'fc2';
    if (id.startsWith('discovery-')) {
      final kind = DiscoveryKind.values.firstWhere(
        (k) => 'discovery-${k.name}' == id,
      );
      await prefs.setString(
        'discovery.filter',
        (kind == DiscoveryKind.recommendations
                ? const DiscoveryFilter.recommendations()
                : DiscoveryFilter(
                    kind: kind,
                    zone: kind == DiscoveryKind.playback
                        ? null
                        : JavdbZone.censored,
                  ))
            .key,
      );
    }
    final sample = args['sample'] == true;
    if (sample) {
      await prefs.setString(
        'browse.3',
        BrowseFilter(
          zone: 3,
          tags: {for (var i = 0; i < 4; i++) 'tag$i': previewGenres[i]},
        ).key,
      );
    }
    if (args['section'] == 'many' || args['section'] == 'few') {
      await prefs.setString(
        'browse.3',
        BrowseFilter(
          zone: 3,
          flags: const ['m', 'c'],
          year: args['section'] == 'many' ? 2025 : null,
          tags: {
            if (args['section'] == 'many')
              for (var i = 0; i < 8; i++) 'tag$i': previewGenres[i],
          },
        ).key,
      );
    }
    currentHost = GlobalKey<_CurrentHostState>();
    runApp(
      CurrentFilterCapture(
        key: UniqueKey(),
        id: id,
        prefs: prefs,
        dark: args['dark'] == true,
        sample: sample,
        section: args['section'] as String?,
      ),
    );
    // Allow production async metadata, then activate its existing control.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final state = currentHost.currentState;
    await state?.open();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    try {
      await channel.invokeMethod<void>('painted', args);
    } on MissingPluginException {
      /* Native bridge absent in widget tests. */
    }
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'show') {
      try {
        await show(call.arguments as Map);
      } catch (error, stack) {
        await channel.invokeMethod<void>('painted', {
          ...call.arguments as Map,
          'error': '$error',
          'stack': '$stack',
        });
      }
    }
  });
  try {
    await show(await channel.invokeMapMethod<dynamic, dynamic>('ready') ?? {});
  } on MissingPluginException {
    await show({});
  }
}

var currentHost = GlobalKey<_CurrentHostState>();

class CurrentFilterCapture extends StatelessWidget {
  const CurrentFilterCapture({
    super.key,
    required this.id,
    required this.prefs,
    this.dark = false,
    this.sample = false,
    this.section,
  });
  final String id;
  final SharedPreferences prefs;
  final bool dark, sample;
  final String? section;
  @override
  Widget build(BuildContext context) {
    final session = CaptureSession();
    final store = MemoryStore();
    final repo = CaptureCatalog(CaptureBase(), session, store);
    final theme = dark ? AppTheme.dark : AppTheme.light;
    return ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(repo),
        catalogMediaLoaderProvider.overrideWithValue((uri, referer, _) async {
          if (uri.host != 'example.invalid') {
            throw StateError('Local fixtures only');
          }
          final number = int.parse(uri.pathSegments.last.split('.').first);
          return (await rootBundle.load(
            'assets/guest/posters/${summaryPosterIds[(number - 1) % summaryPosterIds.length]}.webp',
          )).buffer.asUint8List();
        }),
        supplementSessionProvider.overrideWithValue(session),
        profileProvider.overrideWith(CaptureProfile.new),
        makerFollowsProvider.overrideWith(CaptureMakers.new),
        forumReadRepositoryProvider.overrideWithValue(CaptureForum()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.material(theme),
        scrollBehavior: appScrollBehavior,
        builder: (context, child) => FTheme(data: theme, child: child!),
        home: CurrentHost(
          key: currentHost,
          id: id,
          sample: sample,
          section: section,
        ),
      ),
    );
  }
}

// Traverses the rendered production control and invokes its own callback. Never
// reconstructs a private panel or substitutes a proposal's layout.
bool pressProduction(BuildContext context, bool Function(Widget) matches) {
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    if (matches(e.widget)) {
      found = e;
      return;
    }
    e.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
  if (found == null) return false;
  bool pressed = false;
  void press(Element e) {
    if (pressed) return;
    final w = e.widget;
    if (w is IconButton && w.onPressed != null) {
      w.onPressed!();
      pressed = true;
      return;
    }
    if (w is InkWell && w.onTap != null) {
      w.onTap!();
      pressed = true;
      return;
    }
    if (w is TextButton && w.onPressed != null) {
      w.onPressed!();
      pressed = true;
      return;
    }
    e.visitChildren(press);
  }

  press(found!);
  return pressed;
}

class CurrentHost extends StatefulWidget {
  const CurrentHost({
    super.key,
    required this.id,
    this.sample = false,
    this.section,
  });
  final String id;
  final bool sample;
  final String? section;
  @override
  State<CurrentHost> createState() => _CurrentHostState();
}

class _CurrentHostState extends State<CurrentHost>
    with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 1, vsync: this);
  late final local = LocalFilmFilter(
    tabs,
    index: 0,
    expanded: () => widget.id == 'local-expanded',
  );
  String get id => widget.id;
  @override
  void dispose() {
    local.dispose();
    tabs.dispose();
    super.dispose();
  }

  Future<void> open() async {
    if (const ['none', 'few', 'many'].contains(widget.section)) return;
    if (id.startsWith('local-')) {
      local.onTap(0);
      return;
    }
    if (id.startsWith('forum-')) {
      chooseForumFilters(
        context,
        ForumBoard.values.firstWhere((b) => 'forum-${b.name}' == id),
        const ForumPreference(),
      );
      return;
    }
    final labels = <String, String>{
      'bus': '筛选影片',
      'bus-works': '筛选影片',
      'db-legacy': '筛选影片',
      'fc2': '筛选FC2',
      'actors': '切换演员浏览方式',
    };
    if (id == 'reader' || id == 'resources') return;
    if (id == 'search-source') return;
    if (id == 'search-type' || id == 'search-range') {
      const label = '筛选影片';
      final opened = pressProduction(
        context,
        (w) => w is Tooltip && w.message == label,
      );
      if (!opened) throw StateError('Production menu not found: $id');
      return;
    }
    if (id.startsWith('discovery-')) {
      showDiscoveryFilters(context);
      return;
    }
    final ok = pressProduction(
      context,
      (w) =>
          w is IconButton &&
          ((labels[id] != null && w.tooltip == labels[id]) ||
              ((id.contains('genre') ||
                      id.contains('actor') ||
                      id == 'db-maker' ||
                      id == 'fc2-maker' ||
                      id == 'db-series') &&
                  w.tooltip == '筛选影片')),
    );
    if (!ok) throw StateError('Production trigger not found: $id');
  }

  @override
  Widget build(BuildContext context) {
    if (id.startsWith('search-')) {
      return SearchPage(initialQuery: id == 'search-source' ? null : '样例查询');
    }
    if (id == 'bus-genre') {
      return const GenreMoviesPage(filter: 'javbus:genre:tag0', title: '剧情');
    }
    if (id == 'db-genre' || id == 'fc2-genre') {
      return GenreMoviesPage(
        filter: 'javdb:genre:tag0:${id == 'db-genre' ? 0 : 3}',
        title: '剧情',
      );
    }
    if (id == 'db-maker' || id == 'fc2-maker' || id == 'db-series') {
      return MovieCollectionPage(
        filter: switch (id) {
          'fc2-maker' => 'javdb:maker:sample:3',
          'db-maker' => 'javdb:maker:sample:0',
          _ => 'javdb:series:sample:0',
        },
        title: '样例作品',
      );
    }
    if (id == 'bus-works' || id == 'db-legacy') {
      return MovieCollectionPage(
        filter: id == 'bus-works'
            ? 'javbus:studio:sample'
            : 'javdb:series:sample:3',
        title: '样例作品',
      );
    }
    if (id.endsWith('-actor')) {
      return ActressDetail(
        item: CatalogItem(
          id: id == 'bus-actor'
              ? 'javbus:actress:sample'
              : 'javdb:actress:sample:${id == 'db-actor' ? 0 : 3}',
          kind: ContentKind.actress,
          title: '样例演员',
          subtitle: '',
          body: '',
          actressInfo: const ActressInfo(
            firstWorks: ContentPage([], null),
            workOptions: ActorWorkOptions(
              flags: {'m': '已有磁力', 'c': '含字幕'},
              genres: [CatalogGenre(id: 'tag0', name: '剧情')],
            ),
          ),
        ),
      );
    }
    if (id == 'reader') return const PostPage(id: 'javbus:post:900001');
    if (id == 'resources') {
      return Scaffold(
        appBar: AppBar(title: const Text('样例影片')),
        body: const CustomScrollView(
          slivers: [MovieResourcesSliver(movie: captureMovie)],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(filterPreviewCases.firstWhere((s) => s.id == id).title),
        actions: [
          if (id == 'bus') const LibraryFilterButton(onlyRegular: true),
          if (id == 'fc2') const BrowseFilterButton(zone: 3),
          if (id == 'actors') const ActorBrowseFilterButton(),
        ],
      ),
      body: id.startsWith('local-')
          ? Column(
              children: [
                TabBar(controller: tabs, tabs: [local.tab], onTap: local.onTap),
              ],
            )
          : id == 'fc2'
          ? const SupplementBrowseFeed(zone: 3)
          : const SizedBox.shrink(),
    );
  }
}
