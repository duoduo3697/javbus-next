import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import 'movie_date.dart';

class MovieDateGroup {
  MovieDateGroup(this.date, this.continued, CatalogItem first)
    : items = [first];
  final DateTime? date;
  final bool continued;
  final List<CatalogItem> items;
}

List<MovieDateGroup> groupMovieDates(List<CatalogItem> items) {
  final groups = <MovieDateGroup>[];
  final seen = <DateTime?>{};
  for (final item in items) {
    final date = MovieDate.parse(item.releaseDate);
    if (groups.isNotEmpty && groups.last.date == date) {
      groups.last.items.add(item);
    } else {
      groups.add(
        MovieDateGroup(date, date != null && seen.contains(date), item),
      );
      seen.add(date);
    }
  }
  return groups;
}

class MovieDateGroups extends StatefulWidget {
  const MovieDateGroups({super.key, required this.items});
  final List<CatalogItem> items;

  @override
  State<MovieDateGroups> createState() => _MovieDateGroupsState();
}

class _MovieDateGroupsState extends State<MovieDateGroups>
    with WidgetsBindingObserver {
  final fullDates = <DateTime>{};
  Timer? midnight;
  bool visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    visible = TickerMode.valuesOf(context).enabled;
    scheduleMidnight();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
    scheduleMidnight();
  }

  void scheduleMidnight() {
    midnight?.cancel();
    final state = WidgetsBinding.instance.lifecycleState;
    if (!visible || (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    final now = DateTime.now();
    midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        setState(() {});
        scheduleMidnight();
      },
    );
  }

  @override
  void dispose() {
    midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final colors = context.theme.colors;
    final scale = MediaQuery.textScalerOf(context).scale(17) / 17;
    final groups = groupMovieDates(widget.items);
    final headerExtent = math.max(56.0, 48 * scale);
    return SliverMainAxisGroup(
      slivers: [
        for (final group in groups)
          SliverMainAxisGroup(
            key: ValueKey('movie-date:${group.date}:${group.items.first.id}'),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _DateHeader(
                  extent: headerExtent,
                  header: ColoredBox(
                    color: colors.background,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: group.date == null
                                ? Text(
                                    '日期未提供',
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                      color: colors.foreground,
                                    ),
                                  )
                                : Tooltip(
                                    message: MovieDate.full(group.date!),
                                    child: TextButton(
                                      onPressed: () => setState(() {
                                        if (!fullDates.add(group.date!)) {
                                          fullDates.remove(group.date!);
                                        }
                                      }),
                                      style: TextButton.styleFrom(
                                        padding: EdgeInsets.zero,
                                        alignment: Alignment.centerLeft,
                                        minimumSize: const Size(48, 48),
                                        foregroundColor: colors.foreground,
                                        textStyle: const TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      child: Text(
                                        fullDates.contains(group.date)
                                            ? MovieDate.full(group.date!)
                                            : MovieDate.label(group.date!, now),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        semanticsLabel:
                                            '发行日期：${MovieDate.full(group.date!)}，点击切换日期格式',
                                      ),
                                    ),
                                  ),
                          ),
                          if (group.continued) ...[
                            const SizedBox(width: 8),
                            Text(
                              '续',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.mutedForeground,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              ItemGrid(
                items: group.items,
                showReleaseDate: false,
                resizeAnchor: MovieGridAnchor(
                  headerExtent: headerExtent,
                  last: identical(group, groups.last),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _DateHeader extends SliverPersistentHeaderDelegate {
  _DateHeader({required this.extent, required this.header});
  final double extent;
  final Widget header;
  @override
  double get minExtent => extent;
  @override
  double get maxExtent => extent;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox.expand(child: header);
  @override
  bool shouldRebuild(_DateHeader oldDelegate) =>
      oldDelegate.extent != extent || oldDelegate.header != header;
}
