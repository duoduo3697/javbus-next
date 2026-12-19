import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import 'genre_picker.dart';
export 'genre_picker.dart' show genreDirectoryProvider;
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/filter_summary.dart';
import '../auth/auth_repository.dart';
import '../javdb/browse_page.dart';
import '../javdb/browse_filter.dart';
import '../javdb/supplement_state.dart';
import 'genre_selection.dart';

class GenreMoviesPage extends ConsumerStatefulWidget {
  const GenreMoviesPage({super.key, required this.filter, this.title});
  final String filter;
  final String? title;
  @override
  ConsumerState<GenreMoviesPage> createState() => _GenreMoviesPageState();
}

class _GenreMoviesPageState extends ConsumerState<GenreMoviesPage> {
  GenreSelection? selection;
  BrowseFilter? dbFilter;
  Object? ticket;
  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  void didUpdateWidget(GenreMoviesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filter != widget.filter || oldWidget.title != widget.title) {
      initialize();
    }
  }

  void initialize() {
    selection = null;
    dbFilter = null;
    ticket = null;
    try {
      final parts = widget.filter.split(':');
      if (parts.length == 4 &&
          parts[0] == 'javdb' &&
          parts[3] == '0' &&
          const ['maker', 'series'].contains(parts[1])) {
        final entity = BrowseEntity.parse({
          'kind': parts[1],
          'id': parts[2],
          'name': widget.title ?? '作品',
        });
        selection = GenreSelection(scope: 'db:0', tags: const {});
        dbFilter = BrowseFilter(zone: 0, entity: entity);
      } else {
        selection = GenreSelection.entry(widget.filter, widget.title);
        if (selection!.isDb) {
          dbFilter = ref
              .read(browseFilterProvider(selection!.zone))
              .copyWith(tags: selection!.tags);
        }
      }
      ticket = sessionTicket();
    } on Object {
      /* Invalid legacy route shows an honest unavailable state. */
    }
  }

  Object? sessionTicket() {
    if (selection?.isDb == true) {
      final session = ref.read(supplementSessionProvider);
      return (session?.owner, session?.revision, session?.available);
    }
    final auth = ref.read(authRepositoryProvider);
    return (auth?.user?.owner, auth?.revision, auth?.verified);
  }

  Future<void> edit() async {
    final current = selection!;
    if (current.isDb) {
      final range = ref.read(
        current.zone == 3 ? fc2MovieRangeProvider : movieRangeProvider,
      );
      final initial = dbFilter!.copyWith(
        flags: [
          ...dbFilter!.flags.where((f) => f != 'm'),
          if (range == MovieRange.magnet) 'm',
        ],
      );
      final result = await editBrowseFilters(
        context,
        initial,
        onApply: (value) async {
          if (!mounted || ticket != sessionTicket()) {
            throw const CatalogFailure('账号状态已变化，请重新进入');
          }
          await ref
              .read(
                current.zone == 3
                    ? fc2MovieRangeProvider.notifier
                    : movieRangeProvider.notifier,
              )
              .select(
                value.flags.contains('m') ? MovieRange.magnet : MovieRange.all,
              );
        },
      );
      if (mounted && result != null && ticket == sessionTicket()) {
        setState(() {
          dbFilter = result;
          selection = current.withTags(result.tags);
        });
      }
      return;
    }
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.theme.colors.background,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => BusGenreFilterSheet(
        tags: current.tags,
        range: ref.read(movieRangeProvider),
        valid: () => mounted && ticket == sessionTicket(),
        onApply: (tags, range) async {
          if (!mounted || ticket != sessionTicket()) {
            throw const CatalogFailure('账号状态已变化');
          }
          await ref.read(movieRangeProvider.notifier).select(range);
        },
      ),
    );
    if (mounted && result != null && ticket == sessionTicket()) {
      setState(() => selection = current.withTags(result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = selection;
    final range = ref.watch(
      s?.scope == 'db:3' ? fc2MovieRangeProvider : movieRangeProvider,
    );
    final filter = s == null
        ? null
        : s.isDb
        ? dbFilter!
              .copyWith(
                flags: [
                  ...dbFilter!.flags.where((f) => f != 'm'),
                  if (range == MovieRange.magnet) 'm',
                ],
              )
              .key
        : s.filter;
    final session = s?.isDb == true
        ? ref.watch(supplementSessionProvider)
        : ref.watch(authRepositoryProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([session]),
      builder: (context, _) {
        final valid =
            s != null &&
            ticket == sessionTicket() &&
            (!s.isDb || ref.read(supplementSessionProvider)?.available == true);
        return Scaffold(
          appBar: AppBar(
            leading: SizedBox.square(
              dimension: 48,
              child: BackButton(
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/');
                  }
                },
              ),
            ),
            actions: [
              if (s != null)
                SizedBox.square(
                  dimension: 48,
                  child: IconButton(
                    tooltip: '筛选影片',
                    onPressed: edit,
                    icon: const Icon(FLucideIcons.slidersHorizontal),
                  ),
                ),
            ],
            title: Text(
              dbFilter?.entity?.name ??
                  '分类影片${s == null ? '' : ' · ${s.source}'}',
            ),
          ),
          body: !valid
              ? StatusView(
                  message: s == null ? '分类暂不可用' : '账号状态已变化，请重新进入',
                  action: s?.isDb == true ? '检查登录' : null,
                  onAction: () => context.push('/me/supplement'),
                )
              : ContentFeed(
                  key: ValueKey((s.scope, filter, ticket, range)),
                  query: FeedQuery(ContentKind.movie, filter: filter),
                  fixedMovieRange: range,
                  movieControls: FilterSummary(
                    onEdit: edit,
                    conditions: [
                      for (final label in {
                        if (range == MovieRange.magnet) '已有磁力',
                        if (s.isDb)
                          ...dbFilter!.conditions.where((v) => v != '已有磁力')
                        else
                          ...s.tags.values,
                      })
                        (label: label, onPressed: edit),
                    ],
                    onReset: () async {
                      try {
                        await ref
                            .read(
                              s.isDb && s.zone == 3
                                  ? fc2MovieRangeProvider.notifier
                                  : movieRangeProvider.notifier,
                            )
                            .select(MovieRange.all);
                        if (mounted && ticket == sessionTicket()) {
                          setState(() {
                            selection = s.withTags({});
                            if (s.isDb) {
                              dbFilter = BrowseFilter(
                                zone: s.zone,
                                entity: dbFilter?.entity,
                              );
                            }
                          });
                        }
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('筛选未保存，请重试')),
                          );
                        }
                      }
                    },
                  ),
                  emptyMessage: '当前条件下暂无影片',
                ),
        );
      },
    );
  }
}
