import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../shared/widgets/filter_panel.dart';

import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/content_widgets.dart';
import '../javdb/browse_state.dart';

final genreDirectoryProvider = FutureProvider.autoDispose
    .family<List<CatalogGenre>, String>((ref, scope) async {
      if (scope == 'bus') {
        return (await ref.watch(catalogProvider).fetchGenres())
            .where(
              (g) =>
                  !const ['javbus:genre:hd', 'javbus:genre:sub'].contains(g.id),
            )
            .toList();
      }
      final zone = scope == 'db:0' ? 0 : 3;
      final groups = await ref.watch(browseTagsProvider(zone).future);
      return [
        for (final group in groups)
          if (!const ['main', 'year', 'month'].contains(group.id))
            for (final entry in group.items.entries)
              CatalogGenre(id: entry.key, name: entry.value, group: group.name),
      ];
    }, retry: (_, _) => null);

/// Controlled choices embedded in the owning filter panel; no nested modal or
/// independent Apply. Hidden selected items remain removable after searching.
class GenreFilterChoices extends ConsumerWidget {
  const GenreFilterChoices({
    super.key,
    required this.scope,
    required this.tags,
    required this.keyword,
    required this.onChanged,
    this.enabled = true,
    this.directory,
  });
  final String scope, keyword;
  final List<CatalogGenre>? directory;
  final Map<String, String> tags;
  final ValueChanged<Map<String, String>> onChanged;
  final bool enabled;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = genreDirectoryProvider(scope);
    final metadata = directory == null ? ref.watch(provider) : null;
    final all = directory ?? metadata?.asData?.value ?? <CatalogGenre>[];
    final visible = all
        .where(
          (g) => g.name.toLowerCase().contains(keyword.trim().toLowerCase()),
        )
        .toList();
    String id(CatalogGenre genre) =>
        scope == 'bus' ? genre.id.substring('javbus:genre:'.length) : genre.id;
    final ids = visible.map(id).toSet();
    final hidden = tags.entries.where((e) => !ids.contains(e.key));
    final groups = <String, List<CatalogGenre>>{};
    for (final g in visible) {
      groups.putIfAbsent(g.group ?? '分类', () => []).add(g);
    }
    Widget choice(String key, String name) => ContentTag(
      label: name,
      count: all.where((g) => id(g) == key).firstOrNull?.count,
      selected: tags.containsKey(key),
      onPressed: !enabled
          ? null
          : () {
              final next = {...tags};
              if (next.containsKey(key)) {
                next.remove(key);
              } else if (next.length < 200) {
                next[key] = name;
              } else {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('最多选择 200 项分类')));
                return;
              }
              onChanged(next);
            },
    );
    Widget choices(Iterable<MapEntry<String, String>> entries) => Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [for (final e in entries) choice(e.key, e.value)],
    );
    Widget heading(String name) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hidden.isNotEmpty) ...[heading('已选'), choices(hidden)],
        for (final group in groups.entries) ...[
          if (groups.length > 1)
            heading(group.key)
          else
            const SizedBox(height: 8),
          choices(group.value.map((g) => MapEntry(id(g), g.name))),
        ],
        if (metadata?.isLoading == true)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        if (metadata?.hasError == true)
          StatusView(
            message: '分类加载失败，已选条件保留',
            action: '重试',
            onAction: () => ref.invalidate(provider),
          ),
        if ((directory != null || metadata?.hasValue == true) &&
            visible.isEmpty)
          const StatusView(message: '没有找到分类'),
      ],
    );
  }
}

class BusGenreFilterSheet extends StatefulWidget {
  const BusGenreFilterSheet({
    super.key,
    required this.tags,
    required this.range,
    required this.valid,
    required this.onApply,
  });
  final Map<String, String> tags;
  final MovieRange range;
  final bool Function() valid;
  final Future<void> Function(Map<String, String>, MovieRange) onApply;
  @override
  State<BusGenreFilterSheet> createState() => _BusGenreFilterSheetState();
}

class _BusGenreFilterSheetState extends State<BusGenreFilterSheet> {
  late Map<String, String> tags = {...widget.tags};
  late MovieRange range = widget.range;
  final search = TextEditingController();
  final searchKey = GlobalKey();
  String keyword = '';
  bool saving = false;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Widget searchField() => TextField(
    key: searchKey,
    controller: search,
    decoration: const InputDecoration(
      hintText: '搜索分类',
      prefixIcon: Icon(FLucideIcons.search),
    ),
    onChanged: (v) => setState(() => keyword = v),
  );
  @override
  Widget build(BuildContext context) => FilterPanel(
    busy: saving,
    search: searchField(),
    onReset: () => setState(() {
      tags = {};
      range = MovieRange.all;
      keyword = '';
      search.clear();
    }),
    onApply: !widget.valid()
        ? null
        : () async {
            setState(() => saving = true);
            try {
              await widget.onApply(tags, range);
              if (context.mounted && widget.valid()) {
                Navigator.pop(context, tags);
              }
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('筛选未保存，请重试')));
              }
            } finally {
              if (mounted) setState(() => saving = false);
            }
          },
    body: (compact) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final value in MovieRange.values)
              ContentTag(
                label: value == MovieRange.all ? '全部影片' : '已有磁力',
                selected: range == value,
                onPressed: saving ? null : () => setState(() => range = value),
              ),
          ],
        ),
        if (!compact) ...[const SizedBox(height: 12), searchField()],
        GenreFilterChoices(
          scope: 'bus',
          tags: tags,
          keyword: keyword,
          enabled: !saving,
          onChanged: (v) => setState(() => tags = v),
        ),
      ],
    ),
  );
}
