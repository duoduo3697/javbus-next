// Review-only A/B layouts. No repositories, accounts or persistent writes.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/app/scroll_behavior.dart';
import 'package:jnext/features/javdb/discovery_filter.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'filter_c_prototype.dart'
    show
        PreviewSection,
        FilterPreviewCase,
        filterPreviewCases,
        discoveryPreviewSections;

enum FilterLayout { a, b }

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.jnext.filterprototype/review');
  void show(Map args) {
    runApp(
      FilterABPrototype(
        key: UniqueKey(),
        layout: args['scheme'] == 'b' ? FilterLayout.b : FilterLayout.a,
        sceneId: args['scene'] as String?,
        section: args['section'] as String?,
        dark: args['dark'] == true,
        sample: args['sample'] == true,
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 700), () async {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      try {
        await channel.invokeMethod<void>('painted', args);
      } on MissingPluginException {
        /* No native bridge in tests. */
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

class FilterABPrototype extends StatelessWidget {
  const FilterABPrototype({
    super.key,
    this.layout = FilterLayout.a,
    this.sceneId,
    this.section,
    this.dark = false,
    this.sample = false,
    this.scale,
  });
  final FilterLayout layout;
  final String? sceneId, section;
  final bool dark, sample;
  final double? scale;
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
          data: scale == null
              ? MediaQuery.of(context)
              : MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale!)),
          child: child!,
        ),
      ),
      home: sceneId == null
          ? Scaffold(
              appBar: AppBar(
                title: Text('方案 ${layout.name.toUpperCase()} · 代码原型'),
              ),
              body: ListView(
                children: [
                  for (final scene in filterPreviewCases)
                    ListTile(
                      title: Text(scene.title),
                      trailing: const Icon(FLucideIcons.chevronRight),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              FilterABHost(scene: scene, layout: layout),
                        ),
                      ),
                    ),
                ],
              ),
            )
          : FilterABHost(
              scene: filterPreviewCases.firstWhere((s) => s.id == sceneId),
              layout: layout,
              section: section,
              sample: sample,
            ),
    );
  }
}

class FilterABHost extends StatefulWidget {
  const FilterABHost({
    super.key,
    required this.scene,
    required this.layout,
    this.section,
    this.sample = false,
  });
  final FilterPreviewCase scene;
  final FilterLayout layout;
  final String? section;
  final bool sample;
  @override
  State<FilterABHost> createState() => _FilterABHostState();
}

class _FilterABHostState extends State<FilterABHost> {
  Map<String, Set<String>> applied = {};
  @override
  void initState() {
    super.initState();
    if (widget.sample) {
      applied = {
        '分类': {'剧情', '新人', '单体作品', '其他'},
      };
    }
    if (!widget.scene.inline) {
      WidgetsBinding.instance.addPostFrameCallback((_) => open());
    }
  }

  Future<void> open() async {
    final media = MediaQuery.of(context);
    final tablet = media.size.shortestSide >= 600;
    final simple =
        widget.scene.sections.length == 1 &&
        widget.scene.sections.first.options.length <= 4;
    Widget editor(BuildContext context) => FilterABEditor(
      scene: widget.scene,
      layout: widget.layout,
      initial: applied,
      initialSection: widget.section,
    );
    final Map<String, Set<String>>? result;
    if (tablet) {
      result = await showDialog<Map<String, Set<String>>>(
        context: context,
        builder: (context) => Dialog(
          backgroundColor: context.theme.colors.background,
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: simple ? 420 : 900),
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
    if (mounted && result != null) setState(() => applied = result!);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.scene.title, style: const TextStyle(fontSize: 18)),
      actions: [
        if (!widget.scene.inline)
          IconButton(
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
            child: Wrap(
              spacing: 8,
              children: [
                for (final label in widget.scene.sections.first.options)
                  if (widget.scene.id == 'resources')
                    ContentTag.resource(
                      label: label,
                      selected: applied['资源']?.contains(label) ?? false,
                      onPressed: () => setState(() {
                        final next = applied.putIfAbsent('资源', () => {});
                        next.contains(label)
                            ? next.remove(label)
                            : next.add(label);
                      }),
                    )
                  else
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
          )
        : FilterSummary(
            conditions: [
              for (final entry in applied.entries)
                for (final value in entry.value)
                  (label: value, onPressed: open),
            ],
            onEdit: open,
            onReset: () => setState(() => applied = {}),
          ),
  );
}

class FilterABEditor extends StatefulWidget {
  const FilterABEditor({
    super.key,
    required this.scene,
    required this.layout,
    this.initial = const {},
    this.initialSection,
  });
  final FilterPreviewCase scene;
  final FilterLayout layout;
  final Map<String, Set<String>> initial;
  final String? initialSection;
  @override
  State<FilterABEditor> createState() => _FilterABEditorState();
}

class _FilterABEditorState extends State<FilterABEditor> {
  late Map<String, Set<String>> values = {
    for (final e in widget.initial.entries) e.key: {...e.value},
  };
  late DiscoveryKind? kind = widget.scene.discovery;
  late String? expanded =
      widget.initialSection ??
      (widget.scene.sections.length == 1
          ? widget.scene.sections.first.label
          : null);
  final keywords = <String, String>{};
  final searches = <String, TextEditingController>{};
  final keys = <String, GlobalKey>{};
  bool yearly = false;
  String? datePart;
  @override
  void initState() {
    super.initState();
    if (widget.initialSection == '年份') {
      expanded = '年月';
      datePart = '年份';
      yearly = true;
      values['范围'] = {'按年份'};
    }
    if (kind != null) {
      values.putIfAbsent('栏目', () => {DiscoveryFilter(kind: kind!).label});
    }
    if (widget.layout == FilterLayout.a && widget.initialSection != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = keys[widget.initialSection]?.currentContext;
        if (target != null) {
          Scrollable.ensureVisible(
            target,
            alignment: 0,
            duration: Duration.zero,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    for (final controller in searches.values) {
      controller.dispose();
    }
    super.dispose();
  }

  List<PreviewSection> get sections => kind == null
      ? widget.scene.sections
      : discoveryPreviewSections(kind!, yearly: yearly);
  Set<String> selected(PreviewSection s) =>
      values[s.label] ??
      (s.multiple || s.toggle || s.options.isEmpty
          ? {}
          : {s.label == '周期' ? '周榜' : s.options.first});
  void choose(PreviewSection s, String label) {
    setState(() {
      final next = {...selected(s)};
      if (s.multiple || s.toggle) {
        next.contains(label) ? next.remove(label) : next.add(label);
      } else {
        next
          ..clear()
          ..add(label);
      }
      values[s.label] = next;
      if (widget.scene.id == 'bus') {
        if (s.label == '分类' && next.isNotEmpty) {
          values.remove('制作商');
          values.remove('系列');
        }
        if (['制作商', '系列'].contains(s.label)) {
          values.remove('分类');
          values.remove(s.label == '系列' ? '制作商' : '系列');
        }
      }
      if (s.label == '栏目' && kind != null) {
        kind = DiscoveryKind.values.firstWhere(
          (k) => DiscoveryFilter(kind: k).label == label,
        );
        values = {
          '栏目': {label},
        };
        yearly = false;
      }
      if (s.label == '范围') yearly = label == '按年份';
    });
    if (widget.scene.immediate) Navigator.pop(context, result());
  }

  Map<String, Set<String>> result() => {
    for (final s in sections)
      if (values[s.label]?.isNotEmpty == true &&
          (s.multiple ||
              s.toggle ||
              values[s.label]!.single !=
                  (s.label == '周期' ? '周榜' : s.options.firstOrNull)))
        s.label: {...values[s.label]!},
    for (final key in ['年份', '月份'])
      if (values[key]?.isNotEmpty == true &&
          !values[key]!.single.startsWith('全部'))
        key: {...values[key]!},
  };
  Widget tags(PreviewSection s, List<String> labels) => LayoutBuilder(
    builder: (context, bounds) => Wrap(
      spacing: 8,
      runSpacing: 0,
      children: [
        for (final label in labels)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth),
            child: ContentTag(
              key: ValueKey('tag-${s.label}-$label'),
              label: label,
              selected: selected(s).contains(label),
              trailingIcon: s.multiple && selected(s).contains(label)
                  ? FLucideIcons.check
                  : null,
              onPressed: () => choose(s, label),
            ),
          ),
      ],
    ),
  );
  Widget options(PreviewSection s) {
    if (s.label == '年月') return dateOptions();
    if (s.toggle) {
      return Row(
        children: [
          Expanded(
            child: Text(s.options.first, style: const TextStyle(fontSize: 14)),
          ),
          Switch.adaptive(
            value: selected(s).isNotEmpty,
            onChanged: (_) => choose(s, s.options.first),
          ),
        ],
      );
    }
    final keyword = keywords[s.label] ?? '';
    final visible = s.options
        .where(
          (label) => label.toLowerCase().contains(keyword.trim().toLowerCase()),
        )
        .toList();
    final hidden = selected(s)
        .where((label) => !visible.contains(label))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (s.search) ...[
          TextField(
            key: ValueKey('search-${s.label}'),
            controller: searches.putIfAbsent(
              s.label,
              TextEditingController.new,
            ),
            decoration: InputDecoration(
              hintText: '搜索${s.label}',
              prefixIcon: const Icon(FLucideIcons.search, size: 18),
            ),
            onChanged: (v) => setState(() => keywords[s.label] = v),
          ),
          const SizedBox(height: 8),
        ],
        if (hidden.isNotEmpty) ...[
          Text(
            '已选',
            style: TextStyle(
              fontSize: 12,
              color: context.theme.colors.mutedForeground,
            ),
          ),
          tags(s, hidden),
          const SizedBox(height: 8),
        ],
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              '没有匹配项',
              style: TextStyle(color: context.theme.colors.mutedForeground),
            ),
          )
        else
          tags(s, visible),
        if (s.label == '期次')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '原型未接入期次目录',
              style: TextStyle(
                fontSize: 12,
                color: context.theme.colors.mutedForeground,
              ),
            ),
          ),
      ],
    );
  }

  Widget dateOptions() {
    final year = PreviewSection('年份', [
      '全部年份',
      for (var y = DateTime.now().year; y >= 1970; y--) '$y 年',
    ]);
    const month = PreviewSection('月份', [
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          children: [
            for (final s in [year, month])
              TextButton(
                onPressed: () => setState(
                  () => datePart = datePart == s.label ? null : s.label,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(values[s.label]?.firstOrNull ?? s.options.first),
                    const SizedBox(width: 8),
                    Icon(
                      datePart == s.label
                          ? FLucideIcons.chevronUp
                          : FLucideIcons.chevronDown,
                      size: 16,
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (datePart != null)
          tags(
            datePart == '年份' ? year : month,
            datePart == '年份' ? year.options : month.options,
          ),
      ],
    );
  }

  String valueLabel(PreviewSection s) {
    if (s.label == '年月') {
      return [
            values['年份']?.firstOrNull,
            values['月份']?.firstOrNull,
          ].whereType<String>().join(' · ').isEmpty
          ? '不限'
          : [
              values['年份']?.firstOrNull,
              values['月份']?.firstOrNull,
            ].whereType<String>().join(' · ');
    }
    final current = selected(s).toList();
    if (s.multiple) return current.isEmpty ? '不限' : current.join('、');
    return current.firstOrNull ?? '不限';
  }

  Widget group(PreviewSection s, {required bool collapsible}) {
    final open = !collapsible || expanded == s.label || sections.length == 1;
    final label = Text(
      s.label,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: context.theme.colors.foreground,
      ),
    );
    return Column(
      key: keys.putIfAbsent(s.label, () => GlobalKey()),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (collapsible && sections.length > 1 && !s.toggle)
          InkWell(
            onTap: () => setState(() => expanded = open ? null : s.label),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                children: [
                  label,
                  const SizedBox(width: 20),
                  if (!open)
                    Expanded(
                      child: Text(
                        valueLabel(s),
                        textAlign: TextAlign.end,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(width: 12),
                  Icon(
                    open ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
                    size: 16,
                  ),
                ],
              ),
            ),
          )
        else if (!s.toggle && sections.length > 1)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: label),
        if (s.toggle || open)
          Padding(
            padding: EdgeInsets.only(bottom: collapsible ? 12 : 0),
            child: options(s),
          ),
      ],
    );
  }

  Widget body(double width) {
    final groups = sections;
    if (widget.layout == FilterLayout.b) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < groups.length; i++) ...[
            group(groups[i], collapsible: true),
            if (i != groups.length - 1)
              Divider(height: 1, color: context.theme.colors.border),
          ],
        ],
      );
    }
    final wide =
        width >= 640 && MediaQuery.textScalerOf(context).scale(14) <= 19;
    if (!wide) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < groups.length; i++) ...[
            group(groups[i], collapsible: false),
            if (i != groups.length - 1) const SizedBox(height: 20),
          ],
        ],
      );
    }
    final short = groups
        .where((s) => !s.search && s.label != '年月' && s.options.length <= 6)
        .toList();
    final long = groups.where((s) => !short.contains(s)).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (short.isNotEmpty)
          Wrap(
            spacing: 32,
            runSpacing: 20,
            children: [
              for (final s in short)
                SizedBox(
                  width: (width - 32) / 2,
                  child: group(s, collapsible: false),
                ),
            ],
          ),
        for (final s in long) ...[
          if (short.isNotEmpty || s != long.first) const SizedBox(height: 20),
          group(s, collapsible: false),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final tablet = media.size.shortestSide >= 600;
    final maxHeight = math.max(
      100.0,
      math.min(
        820.0,
        media.size.height -
            media.viewInsets.bottom -
            media.padding.vertical -
            (tablet ? 48 : 56),
      ),
    );
    final compact = maxHeight < 180;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!compact)
              Padding(
                padding: const EdgeInsets.only(left: 20, right: 8),
                child: SizedBox(
                  height: 56,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.scene.sections.length == 1
                              ? widget.scene.sections.first.label
                              : '筛选',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭筛选',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(FLucideIcons.x, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
            Flexible(
              fit: FlexFit.loose,
              child: SingleChildScrollView(
                key: const ValueKey('ab-body'),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  20,
                  compact ? 0 : 4,
                  20,
                  compact ? 0 : 16,
                ),
                child: LayoutBuilder(
                  builder: (context, bounds) => body(bounds.maxWidth),
                ),
              ),
            ),
            if (!widget.scene.immediate)
              Container(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: context.theme.colors.border),
                  ),
                ),
                padding: EdgeInsets.fromLTRB(
                  20,
                  compact ? 4 : 12,
                  20,
                  compact ? 4 : 16,
                ),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        values.clear();
                        yearly = false;
                        kind = widget.scene.discovery;
                        datePart = null;
                      }),
                      child: const Text('重置'),
                    ),
                    const Spacer(),
                    SizedBox(
                      width: 160,
                      child: FButton(
                        onPress: () => Navigator.pop(context, result()),
                        child: const Text('应用'),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
