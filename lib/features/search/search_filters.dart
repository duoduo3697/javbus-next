import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/filter_panel.dart';
import '../../shared/widgets/filter_summary.dart';
import 'movie_search_controller.dart';
import 'search_session.dart';

extension SearchConditions on SearchFilter {
  List<(String, String)> conditions(MovieRange defaultRange) => [
    if (type != MovieSearchType.all) ('影片类型', movieSearchLabels[type]!),
    if (range != defaultRange) ('资源范围', range.label),
  ];
}

SearchFilter defaultSearchFilter(MovieRange range) =>
    (type: MovieSearchType.all, range: range);

class SearchFilterButton extends StatelessWidget {
  const SearchFilterButton({
    super.key,
    required this.filter,
    required this.defaultRange,
    required this.open,
  });
  final SearchFilter filter;
  final MovieRange defaultRange;
  final VoidCallback open;
  @override
  Widget build(BuildContext context) {
    final count = filter.conditions(defaultRange).length;
    final colors = context.theme.colors;
    return IconButton(
      tooltip: '筛选影片',
      onPressed: open,
      icon: Badge(
        label: Text('$count'),
        isLabelVisible: count > 0,
        backgroundColor: colors.primary,
        textColor: colors.primaryForeground,
        child: Icon(
          FLucideIcons.slidersHorizontal,
          color: count > 0 ? colors.primary : null,
        ),
      ),
    );
  }
}

class SearchFilterSummary extends StatelessWidget {
  const SearchFilterSummary({
    super.key,
    required this.filter,
    required this.defaultRange,
    required this.edit,
    required this.reset,
  });
  final SearchFilter filter;
  final MovieRange defaultRange;
  final ValueChanged<String> edit;
  final VoidCallback reset;
  @override
  Widget build(BuildContext context) => FilterSummary(
    conditions: [
      for (final (group, label) in filter.conditions(defaultRange))
        (label: label, onPressed: () => edit(group)),
    ],
    onReset: reset,
  );
}

Future<SearchFilter?> editSearchFilter(
  BuildContext context,
  SearchFilter initial, {
  required bool showType,
  required MovieRange defaultRange,
  String? group,
}) {
  var draft = initial;
  return showFilterPanel<SearchFilter>(
    context,
    simple: true,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => FilterPanel(
        title: showType ? '筛选' : '资源范围',
        initialGroup: group,
        onReset: () => update(() => draft = defaultSearchFilter(defaultRange)),
        onApply: () => Navigator.pop(context, draft),
        groups: [
          if (showType)
            FilterGroup(
              title: '影片类型',
              child: FilterChoices(
                value: draft.type,
                options: [
                  for (final type in movieSearchLabels.entries)
                    (type.key, type.value),
                ],
                onChanged: (type) =>
                    update(() => draft = (type: type, range: draft.range)),
              ),
            ),
          FilterGroup(
            id: '资源范围',
            title: showType ? '资源范围' : null,
            child: FilterChoices(
              value: draft.range,
              options: const [
                (MovieRange.all, '全部影片'),
                (MovieRange.magnet, '已有磁力'),
              ],
              onChanged: (range) =>
                  update(() => draft = (type: draft.type, range: range)),
            ),
          ),
        ],
      ),
    ),
  );
}
