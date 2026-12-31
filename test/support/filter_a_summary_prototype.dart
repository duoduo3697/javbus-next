// Review-only list-state extension of approved A. Fictional card data in test/;
// actual AppTheme, FilterSummary, ContentFeed/MovieCard and the same A editor.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/app/scroll_behavior.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';

import '../support.dart';
import 'filter_ab_prototype.dart' show FilterABEditor, FilterLayout;
import 'filter_c_prototype.dart' show filterPreviewCases;

enum SummaryScenario { defaults, few, many }

const summaryScenarioLabels = {
  SummaryScenario.defaults: '默认',
  SummaryScenario.few: '少量条件',
  SummaryScenario.many: '多标签',
};

Map<String, Set<String>> summaryInitial(SummaryScenario scenario) =>
    switch (scenario) {
      SummaryScenario.defaults => {},
      SummaryScenario.few => {
        '资源': {'已有磁力', '含字幕'},
      },
      SummaryScenario.many => {
        '资源': {'已有磁力', '含字幕'},
        '年份': {'2025 年'},
        '分类': {'剧情', '新人', '单体作品', '其他', '分类甲', '分类乙', '分类丙', '分类丁'},
      },
    };

const summaryPosterIds = [
  'Q850159',
  'Q151599',
  'Q238211',
  'Q214723',
  'Q778755',
];

class SummaryPreviewCatalog extends TestCatalogRepository {
  SummaryPreviewCatalog({this.includeCovers = true});
  final bool includeCovers;
  int requests = 0;
  late final items = [
    for (var i = 1; i <= 12; i++)
      CatalogItem(
        id: 'summary-sample-$i',
        pageUrl: 'https://example.invalid/summary/$i',
        coverUrl: includeCovers
            ? 'https://example.invalid/summary-covers/$i.webp'
            : null,
        kind: ContentKind.movie,
        title: '样例影片 ${i.toString().padLeft(2, '0')}',
        subtitle: '',
        body: '',
        movieCode: 'SAMPLE-${i.toString().padLeft(3, '0')}',
        movieSource: MovieSource.fc2,
      ),
  ];
  @override
  CatalogItem? find(String id) =>
      items.where((item) => item.id == id).firstOrNull;
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    requests++;
    return ContentPage(items, null);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.jnext.filterprototype/review');
  Future<void> show(Map args) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final scenario = SummaryScenario.values
        .where((v) => v.name == args['scene'])
        .firstOrNull;
    runApp(
      SummaryPrototype(
        key: UniqueKey(),
        preferences: prefs,
        scenario: scenario,
        dark: args['dark'] == true,
        initialSection: args['section'] == 'default'
            ? null
            : args['section'] as String?,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 900));
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    try {
      await channel.invokeMethod<void>('painted', args);
    } on MissingPluginException {
      /* No native bridge in widget tests. */
    }
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'show') await show(call.arguments as Map);
  });
  try {
    await show(await channel.invokeMapMethod<dynamic, dynamic>('ready') ?? {});
  } on MissingPluginException {
    await show({});
  }
}

class SummaryPrototype extends StatefulWidget {
  const SummaryPrototype({
    super.key,
    required this.preferences,
    this.scenario,
    this.dark = false,
    this.scale,
    this.catalog,
    this.initialSection,
  });
  final SharedPreferences preferences;
  final SummaryScenario? scenario;
  final bool dark;
  final double? scale;
  final SummaryPreviewCatalog? catalog;
  final String? initialSection;
  @override
  State<SummaryPrototype> createState() => _SummaryPrototypeState();
}

class _SummaryPrototypeState extends State<SummaryPrototype> {
  late final catalog = widget.catalog ?? SummaryPreviewCatalog();
  final store = MemoryStore();
  late final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) {
          final scenario =
              SummaryScenario.values
                  .where((v) => v.name == state.uri.queryParameters['state'])
                  .firstOrNull ??
              widget.scenario;
          if (scenario != null) {
            return SummaryPreviewPage(
              key: ValueKey(scenario),
              scenario: scenario,
              initialSection: widget.initialSection,
            );
          }
          return Scaffold(
            appBar: AppBar(title: const Text('A 方案 · 列表状态')),
            body: ListView(
              children: [
                for (final s in SummaryScenario.values)
                  ListTile(
                    title: Text(summaryScenarioLabels[s]!),
                    trailing: const Icon(FLucideIcons.chevronRight),
                    onTap: () => context.go('/?state=${s.name}'),
                  ),
              ],
            ),
          );
        },
      ),
      GoRoute(
        path: '/detail/:id',
        builder: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('样例影片')),
          body: const Center(child: Text('样例卡片用于筛选布局评审')),
        ),
      ),
    ],
  );
  @override
  void dispose() {
    router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.dark ? AppTheme.dark : AppTheme.light;
    return ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(widget.preferences),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(catalog),
        catalogMediaLoaderProvider.overrideWithValue((uri, referer, _) async {
          if (uri.host != 'example.invalid') {
            throw StateError('Only fixture assets are available');
          }
          final number = int.parse(uri.pathSegments.last.split('.').first);
          return (await rootBundle.load(
            'assets/guest/posters/${summaryPosterIds[(number - 1) % summaryPosterIds.length]}.webp',
          )).buffer.asUint8List();
        }),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerConfig: router,
        theme: AppTheme.material(theme),
        scrollBehavior: appScrollBehavior,
        builder: (context, child) => FTheme(
          data: theme,
          child: MediaQuery(
            data: widget.scale == null
                ? MediaQuery.of(context)
                : MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(widget.scale!)),
            child: child!,
          ),
        ),
      ),
    );
  }
}

class SummaryPreviewPage extends StatefulWidget {
  const SummaryPreviewPage({
    super.key,
    required this.scenario,
    this.initialSection,
  });
  final SummaryScenario scenario;
  final String? initialSection;
  @override
  State<SummaryPreviewPage> createState() => _SummaryPreviewPageState();
}

class _SummaryPreviewPageState extends State<SummaryPreviewPage> {
  late Map<String, Set<String>> applied = summaryInitial(widget.scenario);
  int revision = 0;
  @override
  void initState() {
    super.initState();
    if (widget.initialSection != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        open(widget.initialSection);
      });
    }
  }

  Future<void> open([String? section]) async {
    final media = MediaQuery.of(context);
    final tablet = media.size.shortestSide >= 600;
    Widget editor(BuildContext context) => FilterABEditor(
      scene: filterPreviewCases.firstWhere((s) => s.id == 'fc2'),
      layout: FilterLayout.a,
      initial: applied,
      initialSection: section,
    );
    final Map<String, Set<String>>? result;
    if (tablet) {
      result = await showDialog<Map<String, Set<String>>>(
        context: context,
        builder: (context) => Dialog(
          backgroundColor: context.theme.colors.background,
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: editor(context),
          ),
        ),
      );
    } else {
      result = await showModalBottomSheet<Map<String, Set<String>>>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 560),
        backgroundColor: context.theme.colors.background,
        builder: (context) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: editor(context),
        ),
      );
    }
    if (mounted && result != null) {
      setState(() {
        applied = {
          for (final e in result!.entries) e.key: {...e.value},
        };
        revision++;
      });
    }
  }

  List<({String label, VoidCallback onPressed})> get conditions => [
    if (applied['资源']?.isNotEmpty == true)
      (label: applied['资源']!.join(' · '), onPressed: () => open('资源')),
    if (applied['排序']?.isNotEmpty == true)
      (label: applied['排序']!.join(''), onPressed: () => open('排序')),
    if (applied['年份']?.isNotEmpty == true || applied['月份']?.isNotEmpty == true)
      (
        label: [...applied['年份'] ?? {}, ...applied['月份'] ?? {}].join(' · '),
        onPressed: () => open('年月'),
      ),
    if (applied['分类']?.isNotEmpty == true)
      (label: applied['分类']!.join('、'), onPressed: () => open('分类')),
  ];
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: '筛选影片',
        onPressed: () => open(),
        icon: const Icon(FLucideIcons.slidersHorizontal),
      ),
      title: const Text('FC2 影片', style: TextStyle(fontSize: 18)),
    ),
    body: ContentFeed(
      key: ValueKey(('summary-feed', revision)),
      query: const FeedQuery(ContentKind.movie, movieSource: MovieSource.fc2),
      fixedMovieRange: MovieRange.all,
      movieControls: FilterSummary(
        conditions: conditions,
        onReset: () => setState(() {
          applied = {};
          revision++;
        }),
      ),
      groupMoviesByDate: false,
    ),
  );
}
