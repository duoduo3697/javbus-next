// Review-only Flutter prototype. No repositories, accounts or network writes.
// Production themes, buttons, summaries and condition models are imported below.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/app/scroll_behavior.dart';
import 'package:jnext/features/javdb/actor_browse.dart';
import 'package:jnext/features/javdb/browse_filter.dart';
import 'package:jnext/features/javdb/discovery_filter.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

class PreviewSection {
  const PreviewSection(
    this.label,
    this.options, {
    this.multiple = false,
    this.search = false,
    this.toggle = false,
  });
  final String label;
  final List<String> options;
  final bool multiple, search, toggle;
}

// Explicit fictional directory entries; not a copy of account collections.
const previewGenres = [
  '剧情',
  '新人',
  '单体作品',
  '其他',
  '分类甲',
  '分类乙',
  '分类丙',
  '分类丁',
  '分类戊',
  '分类己',
  '分类庚',
  '分类辛',
];
const rangeSection = PreviewSection('资源', ['全部影片', '已有磁力']);
const genreSection = PreviewSection(
  '分类',
  previewGenres,
  multiple: true,
  search: true,
);

class FilterPreviewCase {
  const FilterPreviewCase(
    this.id,
    this.title,
    this.sections, {
    this.immediate = false,
    this.inline = false,
    this.discovery,
  });
  final String id, title;
  final List<PreviewSection> sections;
  final bool immediate, inline;
  final DiscoveryKind? discovery;
}

List<PreviewSection> browsePreviewSections(BrowseFilter filter) => [
  PreviewSection('资源', [
    for (final entry
        in (filter.isActor
                ? BrowseFilter.actorFlagLabels
                : BrowseFilter.flagLabels)
            .entries)
      if (filter.allowedFlags.contains(entry.key) &&
          !(filter.isActor && entry.key == 's'))
        entry.value,
  ], multiple: true),
  if (filter.allowedSorts.length > 1)
    PreviewSection('排序', [
      for (final value in filter.allowedSorts) BrowseFilter.sortLabels[value]!,
    ]),
  if (filter.entity == null) const PreviewSection('年月', []),
  genreSection,
];

List<PreviewSection> forumPreviewSections(ForumBoard board) => [
  if (board.filters.isNotEmpty)
    PreviewSection(board == ForumBoard.help ? '状态' : '分类', [
      board == ForumBoard.help ? '全部状态' : '全部分类',
      ...board.filters,
    ]),
  PreviewSection('排序', [for (final order in ForumOrder.values) order.label]),
  PreviewSection('时间', [for (final value in ForumActivity.values) value.label]),
  const PreviewSection('精华', ['仅看精华'], toggle: true),
  const PreviewSection('主题', ['全部', '投票']),
];

List<PreviewSection> discoveryPreviewSections(
  DiscoveryKind kind, {
  bool yearly = false,
}) => [
  PreviewSection('栏目', [
    for (final kind in DiscoveryKind.values) DiscoveryFilter(kind: kind).label,
  ]),
  if (kind == DiscoveryKind.recommendations)
    const PreviewSection('期次', ['最新一期'])
  else ...[
    if (kind != DiscoveryKind.playback)
      PreviewSection('范围', [
        '有码',
        'FC2',
        if (kind == DiscoveryKind.top250) ...['全部影片', '按年份'],
      ]),
    if (kind == DiscoveryKind.top250 && yearly)
      PreviewSection('年份', [
        for (var year = DateTime.now().year; year >= 1970; year--) '$year 年',
      ]),
    if (kind != DiscoveryKind.top250)
      const PreviewSection('周期', ['日榜', '周榜', '月榜']),
  ],
];

final filterPreviewCases = <FilterPreviewCase>[
  const FilterPreviewCase('bus', '有码影片', [
    rangeSection,
    genreSection,
    PreviewSection('制作商', [
      '全部制作商',
      '制作商甲',
      '制作商乙',
      '制作商丙',
      '制作商丁',
      '制作商戊',
    ], search: true),
    PreviewSection('系列', ['全部系列', '系列甲', '系列乙', '系列丙', '系列丁'], search: true),
  ]),
  FilterPreviewCase(
    'fc2',
    'FC2 影片',
    browsePreviewSections(const BrowseFilter(zone: 3)),
  ),
  const FilterPreviewCase('bus-genre', '分类影片 · Bus', [
    rangeSection,
    genreSection,
  ]),
  FilterPreviewCase(
    'db-genre',
    '分类影片 · DB',
    browsePreviewSections(const BrowseFilter(zone: 0)),
  ),
  FilterPreviewCase(
    'fc2-genre',
    '分类影片 · FC2',
    browsePreviewSections(const BrowseFilter(zone: 3)),
  ),
  const FilterPreviewCase('bus-works', 'Bus 厂商／发行商／系列', [
    rangeSection,
  ], immediate: true),
  FilterPreviewCase(
    'db-maker',
    'DB 制作商作品',
    browsePreviewSections(
      const BrowseFilter(
        zone: 0,
        entity: BrowseEntity('maker', 'sample', '制作商示例'),
      ),
    ),
  ),
  FilterPreviewCase(
    'db-series',
    'DB 系列作品',
    browsePreviewSections(
      const BrowseFilter(
        zone: 0,
        entity: BrowseEntity('series', 'sample', '系列示例'),
      ),
    ),
  ),
  const FilterPreviewCase('db-legacy', 'DB 兼容作品', [
    rangeSection,
  ], immediate: true),
  FilterPreviewCase('actors', '演员浏览', [
    PreviewSection('浏览方式', [
      for (final mode in ActorBrowseMode.values) mode.label,
    ]),
  ]),
  const FilterPreviewCase('bus-actor', 'Bus 演员作品', [rangeSection]),
  const FilterPreviewCase('fc2-actor', 'FC2 演员作品', [rangeSection]),
  FilterPreviewCase(
    'db-actor',
    'DB 演员作品',
    browsePreviewSections(
      const BrowseFilter(
        zone: 0,
        entity: BrowseEntity('actor', 'sample', '演员示例'),
      ),
    ),
  ),
  for (final kind in DiscoveryKind.values)
    FilterPreviewCase(
      'discovery-${kind.name}',
      DiscoveryFilter(kind: kind).label,
      discoveryPreviewSections(kind),
      discovery: kind,
    ),
  for (final board in ForumBoard.values)
    FilterPreviewCase(
      'forum-${board.name}',
      '论坛 · ${board.label}',
      forumPreviewSections(board),
    ),
  const FilterPreviewCase('search-source', '搜索来源', [
    PreviewSection('来源', ['片源库', '论坛']),
  ], immediate: true),
  FilterPreviewCase('search-type', '搜索影片类型', [
    PreviewSection('影片类型', movieSearchLabels.values.toList()),
  ], immediate: true),
  const FilterPreviewCase('search-range', '搜索资源范围', [
    rangeSection,
  ], immediate: true),
  const FilterPreviewCase('local-expanded', '我的影片 · 已登录补充账号', [
    PreviewSection('影片', ['有码', 'FC2', '未匹配']),
  ], immediate: true),
  const FilterPreviewCase('local-basic', '我的影片 · 基础范围', [
    PreviewSection('影片', ['已匹配', '未匹配']),
  ], immediate: true),
  const FilterPreviewCase(
    'resources',
    '影片资源',
    [
      PreviewSection('资源', ['高清', '字幕'], multiple: true),
    ],
    immediate: true,
    inline: true,
  ),
  const FilterPreviewCase(
    'reader',
    '帖子正文',
    [
      PreviewSection('正文', ['看全部', '看楼主']),
    ],
    immediate: true,
    inline: true,
  ),
];

// The optional channel exists only in the isolated review APK, never in lib/.
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.jnext.filterprototype/review');
  void show(Map<dynamic, dynamic> arguments) {
    runApp(
      FilterCPrototype(
        key: UniqueKey(),
        initialCase: arguments['scene'] as String?,
        initialSection: arguments['section'] as String?,
        dark: arguments['dark'] == true,
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 600), () async {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      try {
        await channel.invokeMethod<void>('painted', arguments);
      } on MissingPluginException {
        // Widget tests and normal Flutter runners have no review bridge.
      }
    });
  }

  channel.setMethodCallHandler((call) async {
    if (call.method == 'show') show(call.arguments as Map);
  });
  try {
    show(await channel.invokeMapMethod<dynamic, dynamic>('ready') ?? {});
  } on MissingPluginException {
    show({});
  }
}

class FilterCPrototype extends StatefulWidget {
  const FilterCPrototype({
    super.key,
    this.initialCase,
    this.initialSection,
    this.dark = false,
    this.textScale,
  });
  final String? initialCase, initialSection;
  final bool dark;
  final double? textScale;
  @override
  State<FilterCPrototype> createState() => _FilterCPrototypeState();
}

class _FilterCPrototypeState extends State<FilterCPrototype> {
  late bool dark = widget.dark;
  @override
  Widget build(BuildContext context) {
    final theme = dark ? AppTheme.dark : AppTheme.light;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.material(theme),
      scrollBehavior: appScrollBehavior,
      builder: (context, child) => FTheme(
        data: theme,
        child: MediaQuery(
          data: widget.textScale == null
              ? MediaQuery.of(context)
              : MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(widget.textScale!)),
          child: child!,
        ),
      ),
      home: widget.initialCase != null
          ? FilterPreviewHost(
              scene: filterPreviewCases.firstWhere(
                (c) => c.id == widget.initialCase,
              ),
              initialSection: widget.initialSection,
            )
          : Scaffold(
              appBar: AppBar(
                title: const Text('筛选原型 · 代码渲染'),
                actions: [
                  IconButton(
                    tooltip: '切换主题',
                    onPressed: () => setState(() => dark = !dark),
                    icon: Icon(dark ? FLucideIcons.sun : FLucideIcons.moon),
                  ),
                ],
              ),
              body: Builder(
                builder: (context) => ListView(
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        '测试目录中的布局原型。沿用正式主题与控件，目录与收藏名称为虚构夹具；不访问账号或站点。',
                      ),
                    ),
                    for (final scene in filterPreviewCases)
                      ListTile(
                        title: Text(scene.title),
                        trailing: const Icon(FLucideIcons.chevronRight),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => FilterPreviewHost(scene: scene),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

class FilterPreviewHost extends StatefulWidget {
  const FilterPreviewHost({
    super.key,
    required this.scene,
    this.initialSection,
  });
  final FilterPreviewCase scene;
  final String? initialSection;
  @override
  State<FilterPreviewHost> createState() => _FilterPreviewHostState();
}

class _FilterPreviewHostState extends State<FilterPreviewHost> {
  Map<String, Set<String>> applied = {};
  final anchor = GlobalKey();
  @override
  void initState() {
    super.initState();
    if (!widget.scene.inline) {
      WidgetsBinding.instance.addPostFrameCallback((_) => open());
    }
  }

  Future<void> open() async {
    final result = await showFilterCPreview(
      context,
      widget.scene,
      initialSection: widget.initialSection,
      initial: applied,
      anchor: anchor,
    );
    if (result != null && mounted) setState(() => applied = result);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.scene.title, style: const TextStyle(fontSize: 18)),
      actions: [
        if (!widget.scene.inline)
          IconButton(
            key: anchor,
            tooltip: '打开筛选',
            onPressed: open,
            icon: const Icon(FLucideIcons.slidersHorizontal),
          ),
        const SizedBox(width: 8),
      ],
    ),
    body: widget.scene.inline
        ? Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.scene.id == 'resources')
                  Wrap(
                    spacing: 8,
                    children: [
                      ContentTag(
                        label: '全部',
                        selected: applied.isEmpty,
                        onPressed: () => setState(() => applied = {}),
                      ),
                      for (final label in ['高清', '字幕'])
                        ContentTag.resource(
                          label: label,
                          selected: applied['资源']?.contains(label) ?? false,
                          onPressed: () => setState(() {
                            final selected = applied.putIfAbsent(
                              '资源',
                              () => {},
                            );
                            selected.contains(label)
                                ? selected.remove(label)
                                : selected.add(label);
                            if (selected.isEmpty) applied = {};
                          }),
                        ),
                    ],
                  )
                else
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final label in ['看全部', '看楼主'])
                        TextButton(
                          onPressed: () => setState(
                            () => applied = {
                              '正文': {label},
                            },
                          ),
                          child: Text(label),
                        ),
                    ],
                  ),
              ],
            ),
          )
        : Column(
            children: [
              FilterSummary(
                conditions: [
                  for (final entry in applied.entries)
                    for (final value in entry.value)
                      (label: value, onPressed: open),
                ],
                onEdit: open,
                onReset: () => setState(() => applied = {}),
              ),
              const Expanded(
                child: Center(
                  child: Text('筛选布局预览', style: TextStyle(fontSize: 14)),
                ),
              ),
            ],
          ),
  );
}

Future<Map<String, Set<String>>?> showFilterCPreview(
  BuildContext context,
  FilterPreviewCase scene, {
  String? initialSection,
  Map<String, Set<String>> initial = const {},
  GlobalKey? anchor,
}) {
  final media = MediaQuery.of(context);
  final tablet = media.size.shortestSide >= 600;
  Widget editor(BuildContext context) => FilterCEditor(
    scene: scene,
    initialSection: initialSection,
    initial: initial,
  );
  if (tablet && scene.sections.length == 1) {
    // Keep short tasks close to their trigger while respecting the safe area.
    final box = anchor?.currentContext?.findRenderObject() as RenderBox?;
    final point = box?.localToGlobal(Offset.zero) ?? const Offset(32, 32);
    return showGeneralDialog<Map<String, Set<String>>>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭筛选',
      barrierColor: Colors.black.withValues(alpha: .24),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => SafeArea(
        child: Stack(
          children: [
            Positioned(
              top: math.min(point.dy + 48, media.size.height - 380),
              right: 24,
              width: math.min(380, media.size.width - 48),
              child: Material(
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                color: context.theme.colors.background,
                child: editor(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
  if (tablet) {
    return showDialog<Map<String, Set<String>>>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: context.theme.colors.background,
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: math.min(1040, media.size.width - 48),
          height: math.min(
            680,
            media.size.height - media.viewInsets.bottom - 48,
          ),
          child: editor(context),
        ),
      ),
    );
  }
  return showModalBottomSheet<Map<String, Set<String>>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    useRootNavigator: true,
    showDragHandle: true,
    backgroundColor: context.theme.colors.background,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: editor(context),
    ),
  );
}

class FilterCEditor extends StatefulWidget {
  const FilterCEditor({
    super.key,
    required this.scene,
    this.initialSection,
    this.initial = const {},
  });
  final FilterPreviewCase scene;
  final String? initialSection;
  final Map<String, Set<String>> initial;
  @override
  State<FilterCEditor> createState() => _FilterCEditorState();
}

class _FilterCEditorState extends State<FilterCEditor> {
  late Map<String, Set<String>> values = {
    for (final entry in widget.initial.entries) entry.key: {...entry.value},
  };
  late DiscoveryKind? kind = widget.scene.discovery;
  late String active =
      widget.initialSection ?? widget.scene.sections.first.label;
  final search = TextEditingController();
  String keyword = '';
  bool yearly = false;
  @override
  void initState() {
    super.initState();
    if (active == '年份') {
      yearly = true;
      values['范围'] = {'按年份'};
    }
    if (kind != null) {
      values.putIfAbsent('栏目', () => {DiscoveryFilter(kind: kind!).label});
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  List<PreviewSection> get sections => kind == null
      ? widget.scene.sections
      : discoveryPreviewSections(kind!, yearly: yearly);
  Set<String> selected(PreviewSection section) =>
      values[section.label] ??
      (section.multiple || section.toggle || section.options.isEmpty
          ? {}
          : {section.label == '周期' ? '周榜' : section.options.first});
  void choose(PreviewSection section, String label) {
    setState(() {
      final next = {...selected(section)};
      if (section.multiple || section.toggle) {
        next.contains(label) ? next.remove(label) : next.add(label);
      } else {
        next.clear();
        next.add(label);
      }
      values[section.label] = next;
      if (widget.scene.id == 'bus') {
        if (section.label == '分类' && next.isNotEmpty) {
          values.remove('制作商');
          values.remove('系列');
        }
        if (['制作商', '系列'].contains(section.label)) {
          values.remove('分类');
          values.remove(section.label == '系列' ? '制作商' : '系列');
        }
      }
      if (section.label == '栏目' && kind != null) {
        kind = DiscoveryKind.values.firstWhere(
          (k) => DiscoveryFilter(kind: k).label == label,
        );
        values = {
          '栏目': {label},
        };
        yearly = false;
      }
      if (section.label == '范围') yearly = label == '按年份';
    });
    if (widget.scene.immediate) Navigator.pop(context, result());
  }

  Map<String, Set<String>> result() => {
    for (final section in sections)
      if (values[section.label]?.isNotEmpty == true &&
          (section.multiple ||
              section.toggle ||
              values[section.label]!.single !=
                  (section.label == '周期' ? '周榜' : section.options.firstOrNull)))
        section.label: {...values[section.label]!},
    for (final key in ['年份', '月份'])
      if (values[key]?.isNotEmpty == true &&
          !values[key]!.single.startsWith('全部'))
        key: {...values[key]!},
  };

  Widget choice(PreviewSection section, String label) {
    final checked = selected(section).contains(label);
    return SizedBox(
      width: double.infinity,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => choose(section, label),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              if (section.toggle) ...[
                Expanded(
                  child: Text(label, style: const TextStyle(fontSize: 14)),
                ),
                Switch.adaptive(
                  value: checked,
                  onChanged: (_) => choose(section, label),
                ),
              ] else ...[
                SizedBox(
                  width: 40,
                  child: section.multiple
                      ? Checkbox(
                          value: checked,
                          onChanged: (_) => choose(section, label),
                        )
                      : Radio<String>(value: label),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      label,
                      style: const TextStyle(fontSize: 14, height: 1.4),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget choices(
    PreviewSection section,
    List<String> labels,
    double width,
    double scale,
  ) {
    final columns = section.toggle
        ? 1
        : math.max(1, math.min(3, (width / (230 * scale)).floor()));
    final body = Wrap(
      spacing: 16,
      runSpacing: 2,
      children: [
        for (final label in labels)
          SizedBox(
            width: (width - (columns - 1) * 16) / columns,
            child: choice(section, label),
          ),
      ],
    );
    return section.multiple || section.toggle
        ? body
        : RadioGroup<String>(
            groupValue: selected(section).firstOrNull,
            onChanged: (label) {
              if (label != null) choose(section, label);
            },
            child: body,
          );
  }

  Widget options(PreviewSection section) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final visible = section.options
          .where(
            (label) =>
                label.toLowerCase().contains(keyword.trim().toLowerCase()),
          )
          .toList();
      final hidden = selected(section)
          .where((label) => !visible.contains(label))
          .toList();
      if (section.label == '年月') {
        final years = PreviewSection('年份', [
          '全部年份',
          for (var y = DateTime.now().year; y >= 1970; y--) '$y 年',
        ]);
        const months = PreviewSection('月份', [
          '全部月份',
          '1 月',
          '2 月',
          '3 月',
          '4 月',
          '5 月',
          '6 月',
          '7 月',
          '8 月',
          '9 月',
          '10 月',
          '11 月',
          '12 月',
        ]);
        Widget part(PreviewSection s, double width) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.label,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            choices(s, s.options, width, scale),
          ],
        );
        return SingleChildScrollView(
          child: bounds.maxWidth >= 520 * scale
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: (bounds.maxWidth - 24) * .42,
                      child: part(years, (bounds.maxWidth - 24) * .42),
                    ),
                    const SizedBox(width: 24),
                    SizedBox(
                      width: (bounds.maxWidth - 24) * .58,
                      child: part(months, (bounds.maxWidth - 24) * .58),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    part(months, bounds.maxWidth),
                    const SizedBox(height: 24),
                    part(years, bounds.maxWidth),
                  ],
                ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (section.search) ...[
            TextField(
              key: const ValueKey('filter-search'),
              controller: search,
              decoration: InputDecoration(
                hintText: '搜索${section.label}',
                prefixIcon: const Icon(FLucideIcons.search),
                suffixIcon: keyword.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空搜索',
                        icon: const Icon(FLucideIcons.x),
                        onPressed: () => setState(() {
                          keyword = '';
                          search.clear();
                        }),
                      ),
              ),
              onChanged: (text) => setState(() => keyword = text),
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey('options-${section.label}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hidden.isNotEmpty) ...[
                    const Text(
                      '已选',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    choices(section, hidden, bounds.maxWidth, scale),
                    const SizedBox(height: 16),
                  ],
                  if (visible.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('没有匹配项'),
                    ),
                  choices(section, visible, bounds.maxWidth, scale),
                  if (section.label == '期次')
                    const Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: Text('原型未接入期次目录', style: TextStyle(fontSize: 12)),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final tablet = media.size.shortestSide >= 600;
    final groups = sections;
    if (!groups.any((section) => section.label == active)) {
      active = groups.first.label;
    }
    final section = groups.firstWhere((section) => section.label == active);
    final simple =
        groups.length == 1 && !section.search && section.options.length <= 4;
    final remaining =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    final height = simple
        ? math.min(
            remaining - 48,
            64 +
                section.options.length *
                    math.max(48, media.textScaler.scale(14) * 2.3) +
                (widget.scene.immediate ? 16 : 84),
          )
        : tablet
        ? null
        : math.min(remaining * .82, 760.0);
    return SafeArea(
      top: false,
      child: SizedBox(
        height: height?.toDouble(),
        child: Column(
          mainAxisSize: simple ? MainAxisSize.min : MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 20, right: 8),
              child: SizedBox(
                height: 56,
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '筛选',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭筛选',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(FLucideIcons.x),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (groups.length > 1)
                    SizedBox(
                      width: tablet
                          ? 152
                          : math.min(108, media.size.width * .28),
                      child: ColoredBox(
                        color: context.theme.colors.muted.withValues(alpha: .6),
                        child: ListView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          children: [
                            for (final group in groups)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Semantics(
                                  selected: group.label == active,
                                  button: true,
                                  child: Material(
                                    color: group.label == active
                                        ? context.theme.colors.primary
                                              .withValues(alpha: .12)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () => setState(() {
                                        active = group.label;
                                        keyword = '';
                                        search.clear();
                                      }),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: 48,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 12,
                                          ),
                                          child: Text(
                                            group.label,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: group.label == active
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: group.label == active
                                                  ? context.theme.colors.primary
                                                  : context
                                                        .theme
                                                        .colors
                                                        .foreground,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        tablet ? 24 : 12,
                        12,
                        tablet ? 24 : 12,
                        12,
                      ),
                      child: options(section),
                    ),
                  ),
                ],
              ),
            ),
            if (!widget.scene.immediate) ...[
              Divider(height: 1, color: context.theme.colors.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Row(
                  children: [
                    FButton(
                      variant: .ghost,
                      onPress: () => setState(() {
                        values = {};
                        keyword = '';
                        search.clear();
                        if (kind != null &&
                            kind != DiscoveryKind.recommendations) {
                          kind = DiscoveryKind.movies;
                        }
                        yearly = false;
                      }),
                      child: const Text('重置'),
                    ),
                    if (tablet) const Spacer() else const SizedBox(width: 12),
                    if (tablet)
                      SizedBox(
                        width: 180,
                        child: FButton(
                          onPress: () => Navigator.pop(context, result()),
                          child: const Text('应用'),
                        ),
                      )
                    else
                      Expanded(
                        child: FButton(
                          onPress: () => Navigator.pop(context, result()),
                          child: const Text('应用'),
                        ),
                      ),
                  ],
                ),
              ),
            ] else
              const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
