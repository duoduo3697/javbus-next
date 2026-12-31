import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/filter_summary.dart';
import '../profile/profile_repository.dart';
import 'maker_follow_widgets.dart';
import 'maker_follows.dart';
import 'bus_genres.dart';
import 'genre_picker.dart';
import '../../shared/widgets/filter_panel.dart';
import '../javdb/supplement_state.dart';

MovieRange _defaultRange(MovieSource source) =>
    source == MovieSource.regular ? MovieRange.busDefault : MovieRange.all;

class LibraryFilterButton extends ConsumerWidget {
  const LibraryFilterButton({super.key, this.onlyRegular = false});
  final bool onlyRegular;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signed =
        ref.watch(profileProvider).asData?.value.sessionValid == true;
    final selected = signed
        ? ref.watch(makerFollowsProvider).asData?.value.selected
        : null;
    final source = onlyRegular
        ? MovieSource.regular
        : ref.watch(librarySourceProvider);
    final range = source == MovieSource.fc2
        ? ref.watch(fc2MovieRangeProvider)
        : ref.watch(movieRangeProvider);
    final count =
        (source == MovieSource.fc2 ? 1 : 0) +
        (range != _defaultRange(source) ? 1 : 0) +
        (source == MovieSource.regular
            ? (selected != null ? 1 : ref.watch(busGenresProvider).tags.length)
            : 0);
    return IconButton(
      tooltip: count == 0 ? '筛选影片' : '筛选影片，已启用$count项',
      onPressed: () => showLibraryFilters(context, onlyRegular: onlyRegular),
      icon: Semantics(
        label: '筛选影片',
        value: '$count 项条件',
        child: ExcludeSemantics(
          child: Badge(
            backgroundColor: context.theme.colors.primary,
            textColor: context.theme.colors.primaryForeground,
            isLabelVisible: count > 0,
            label: Text('$count'),
            child: Icon(
              FLucideIcons.slidersHorizontal,
              size: 22,
              color: count > 0 ? context.theme.colors.primary : null,
            ),
          ),
        ),
      ),
    );
  }
}

enum LibraryFilterSection { source, range, genres, maker, series }

Future<void> showLibraryFilters(
  BuildContext context, {
  LibraryFilterSection? section,
  bool onlyFc2 = false,
  bool onlyRegular = false,
}) => showFilterPanel<void>(
  context,
  simple: onlyFc2,
  builder: (_) => _LibraryFilters(
    section: section,
    onlyFc2: onlyFc2,
    onlyRegular: onlyRegular,
  ),
);

class LibraryFilterSummary extends ConsumerWidget {
  const LibraryFilterSummary({
    super.key,
    this.onlyFc2 = false,
    this.onlyRegular = false,
    this.source,
  });
  final bool onlyRegular;
  final bool onlyFc2;
  final MovieSource? source;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(makerFollowsProvider).asData?.value;
    final signed =
        ref.watch(profileProvider).asData?.value.sessionValid == true;
    final MovieSource source = this.source ?? ref.watch(librarySourceProvider);
    final selected = signed && source == MovieSource.regular
        ? state?.selected
        : null;
    final range = source == MovieSource.fc2
        ? ref.watch(fc2MovieRangeProvider)
        : ref.watch(movieRangeProvider);
    final series = selected?.startsWith('javbus:series:') == true;
    final tags = source == MovieSource.regular && selected == null
        ? ref.watch(busGenresProvider).tags.values
        : const <String>[];
    void open(LibraryFilterSection section) => showLibraryFilters(
      context,
      section: section,
      onlyRegular: onlyRegular,
      onlyFc2: onlyFc2,
    );
    return FilterSummary(
      conditions: [
        if (source == MovieSource.fc2 && !onlyFc2)
          (label: 'FC2', onPressed: () => open(LibraryFilterSection.source)),
        if (range != _defaultRange(source))
          (
            label: range.label,
            onPressed: () => open(LibraryFilterSection.range),
          ),
        if (tags.isNotEmpty)
          (
            label: tags.join('、'),
            onPressed: () => open(LibraryFilterSection.genres),
          ),
        if (selected != null)
          (
            label:
                '${series ? '系列' : '制作商'}：${state?.entries[selected]?.displayName ?? '收藏已变化'}',
            onPressed: () => open(
              series ? LibraryFilterSection.series : LibraryFilterSection.maker,
            ),
          ),
      ],
      onReset: () async {
        try {
          await ref
              .read(
                source == MovieSource.fc2
                    ? fc2MovieRangeProvider.notifier
                    : movieRangeProvider.notifier,
              )
              .select(
                _defaultRange(source),
                beforePublish: source == MovieSource.regular
                    ? () => ref
                          .read(busGenresProvider.notifier)
                          .select(
                            {},
                            beforePublish: signed
                                ? () => ref
                                      .read(makerFollowsProvider.notifier)
                                      .select(null)
                                : null,
                          )
                    : null,
              );
        } catch (_) {
          if (context.mounted) {
            showAppFeedback(context, '筛选未保存，请重试');
          }
        }
      },
    );
  }
}

class _LibraryFilters extends ConsumerStatefulWidget {
  const _LibraryFilters({
    this.section,
    this.onlyFc2 = false,
    this.onlyRegular = false,
  });
  final bool onlyRegular;
  final LibraryFilterSection? section;
  final bool onlyFc2;
  @override
  ConsumerState<_LibraryFilters> createState() => _LibraryFiltersState();
}

class _LibraryFiltersState extends ConsumerState<_LibraryFilters> {
  late MovieRange range;
  late MovieSource source;
  late final Map<MovieSource, MovieRange> ranges;
  int? supplementRevision;
  String? selected;
  late Map<String, String> genres;
  late final String? owner;
  bool applying = false;
  String genreKeyword = '';
  int resetRevision = 0;
  final genreSearch = TextEditingController();

  @override
  void dispose() {
    genreSearch.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    source = widget.onlyFc2
        ? MovieSource.fc2
        : widget.onlyRegular
        ? MovieSource.regular
        : ref.read(librarySourceProvider);
    ranges = {
      MovieSource.regular: ref.read(movieRangeProvider),
      MovieSource.fc2: ref.read(fc2MovieRangeProvider),
    };
    range = ranges[source]!;
    genres = {...ref.read(busGenresProvider).tags};

    supplementRevision = ref.read(supplementSessionProvider)?.revision;
    final profile = ref.read(profileProvider).asData?.value;
    owner = profile?.owner;
    selected = profile?.sessionValid == true
        ? ref.read(makerFollowsProvider).asData?.value.selected
        : null;
  }

  Future<void> apply() async {
    setState(() => applying = true);
    try {
      final profile = ref.read(profileProvider).asData?.value;
      if (owner != profile?.owner) throw const CatalogFailure('账号已改变，请重新打开筛选');
      if (source == MovieSource.fc2 &&
          (!ref.read(supplementAvailableProvider) ||
              ref.read(supplementSessionProvider)?.revision !=
                  supplementRevision)) {
        throw const CatalogFailure('账号状态已变化，请重新打开筛选');
      }
      await ref
          .read(
            source == MovieSource.fc2
                ? fc2MovieRangeProvider.notifier
                : movieRangeProvider.notifier,
          )
          .select(
            range,
            beforePublish: () async {
              if (source == MovieSource.regular &&
                  profile?.sessionValid == true) {
                await ref
                    .read(busGenresProvider.notifier)
                    .select(
                      genres,
                      beforePublish: () => ref
                          .read(makerFollowsProvider.notifier)
                          .select(selected),
                    );
              } else if (source == MovieSource.regular) {
                await ref.read(busGenresProvider.notifier).select(genres);
              }
              if (ref.read(librarySourceProvider) != source) {
                await ref.read(librarySourceProvider.notifier).select(source);
              }
            },
          );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        showAppFeedback(
          context,
          error is CatalogFailure ? error.message : '筛选未保存，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider).asData?.value;
    final available = profile?.sessionValid == true && profile?.owner == owner;
    FilterGroup picker(bool series) => FilterGroup(
      id: series ? LibraryFilterSection.series : LibraryFilterSection.maker,
      title: series ? '收藏的系列' : '收藏的制作商',
      fullWidth: true,
      child: MakerPicker(
        key: ValueKey((series, resetRevision)),
        series: series,
        selected: selected,
        enabled: !applying,
        onSelected: (id) => setState(() {
          if (id != null ||
              selected?.startsWith(
                    series ? 'javbus:series:' : 'javbus:studio:',
                  ) ==
                  true) {
            selected = id;
            if (id != null) genres = {};
          }
        }),
      ),
    );
    final canSwitch =
        ref.watch(supplementAvailableProvider) &&
        !widget.onlyFc2 &&
        !widget.onlyRegular;
    return FilterPanel(
      title: widget.onlyFc2 ? '资源' : '筛选',
      initialGroup: widget.section,
      busy: applying,
      onRefresh: () async {
        if (!available || applying || source != MovieSource.regular) {
          return;
        }
        try {
          final follows = ref.read(makerFollowsProvider.notifier);
          await follows.refresh();
          if (!mounted ||
              ref.read(profileProvider).asData?.value.owner != owner) {
            return;
          }
          await follows.refresh(series: true);
        } catch (_) {
          if (context.mounted) {
            showAppFeedback(context, '收藏列表更新失败，请下拉重试');
          }
        }
      },
      onReset: () => setState(() {
        range = _defaultRange(source);
        genreKeyword = '';
        genreSearch.clear();
        resetRevision++;
        if (source == MovieSource.regular) {
          selected = null;
          genres = {};
        }
      }),
      onApply: apply,
      groups: [
        if (canSwitch)
          FilterGroup(
            id: LibraryFilterSection.source,
            title: '影片类型',
            child: FilterChoices<MovieSource>(
              value: source,
              options: const [
                (MovieSource.regular, '普通影片'),
                (MovieSource.fc2, 'FC2'),
              ],
              onChanged: applying
                  ? null
                  : (value) => setState(() {
                      ranges[source] = range;
                      source = value;
                      range = ranges[value]!;
                    }),
            ),
          ),
        FilterGroup(
          id: LibraryFilterSection.range,
          title: widget.onlyFc2 ? null : '资源',
          child: FilterChoices<MovieRange>(
            value: range,
            options: const [
              (MovieRange.all, '全部影片'),
              (MovieRange.magnet, '已有磁力'),
            ],
            onChanged: applying
                ? null
                : (value) => setState(() => range = value),
          ),
        ),
        if (source == MovieSource.regular) ...[
          FilterGroup(
            id: LibraryFilterSection.genres,
            title: '分类',
            fullWidth: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilterSearch(
                  controller: genreSearch,
                  onChanged: (v) => setState(() => genreKeyword = v),
                ),
                GenreFilterChoices(
                  scope: 'bus',
                  tags: genres,
                  keyword: genreKeyword,
                  enabled: !applying,
                  onChanged: (tags) => setState(() {
                    genres = tags;
                    if (tags.isNotEmpty) selected = null;
                  }),
                ),
              ],
            ),
          ),
          if (available) ...[picker(false), picker(true)],
        ],
      ],
    );
  }
}
