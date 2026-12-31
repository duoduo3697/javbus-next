import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/platform_actions.dart';
import '../../shared/data/catalog_source.dart';
import '../../shared/data/catalog.dart';
import '../javdb/supplement_state.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/movie_cards.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../../shared/widgets/image_retention.dart';
import '../../shared/widgets/catalog_image_provider.dart';
import '../forum/forum_images.dart';
import '../update/app_update.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'settings_components.dart';

class BrowsingPage extends StatelessWidget {
  const BrowsingPage({super.key});
  @override
  Widget build(BuildContext context) =>
      const DefaultTabController(length: 2, child: _HistoryBody());
}

class _HistoryBody extends ConsumerStatefulWidget {
  const _HistoryBody();
  @override
  ConsumerState<_HistoryBody> createState() => _HistoryBodyState();
}

class _HistoryBodyState extends ConsumerState<_HistoryBody> {
  static const kinds = ['movie', 'post'];
  final selected = <String>{};
  String? managing;
  bool busy = false;

  void start(String kind, String id) {
    final tabs = DefaultTabController.of(context);
    if (tabs.indexIsChanging || kinds[tabs.index] != kind || managing != null) {
      return;
    }
    setState(() {
      managing = kind;
      selected.add(id);
    });
  }

  void toggle(String id) {
    if (busy) return;
    setState(() {
      if (!selected.remove(id)) selected.add(id);
    });
  }

  void exit() {
    if (busy) return;
    setState(() {
      managing = null;
      selected.clear();
    });
  }

  Future<void> remove(List<String> ids, {bool all = false}) async {
    final kind = managing;
    if (kind == null || busy || ids.isEmpty) return;
    final targets = ids.where(selected.contains).toList();
    if (!all && targets.isEmpty) return;
    final movie = kind == 'movie';
    final label = movie ? '影片' : '帖子';
    final confirmed = await confirm(
      context,
      all ? '清空$label历史？' : '移除所选记录？',
      all
          ? (movie ? '将清空全部影片浏览记录。帖子历史和收藏会保留。' : '将清空全部帖子浏览记录和阅读位置。影片历史和收藏会保留。')
          : (movie ? '仅移除选中的影片浏览记录，收藏会保留。' : '仅移除选中的帖子浏览记录和阅读位置，收藏会保留。'),
      action: all ? '清空' : '移除',
    );
    if (!mounted || !confirmed || busy || managing != kind) return;
    setState(() => busy = true);
    var done = 0;
    try {
      final store = ref.read(localStoreProvider);
      if (all) {
        await store.removeHistory(kind);
      } else {
        try {
          await store.removeHistories(kind, targets);
          done = targets.length;
        } catch (_) {
          // Reconcile only on failure, including stores with partial completion.
          final remaining = (await store.history(kind)).toSet();
          selected.retainAll(remaining);
          done = targets.where((id) => !remaining.contains(id)).length;
          rethrow;
        }
      }
      if (mounted) {
        managing = null;
        selected.clear();
      }
    } catch (_) {
      if (mounted) {
        inform(
          context,
          all
              ? '清空未完成，请重试'
              : done == 0
              ? '移除未完成，请重试'
              : '已移除 $done 条，剩余记录保留，请重试',
        );
      }
    } finally {
      if (mounted) {
        if (managing == null || done > 0) {
          ref.invalidate(browsingProvider(kind));
        }
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final kind = managing;
    final colors = context.theme.colors;
    final ids = kind == null
        ? const <String>[]
        : ref.watch(browsingProvider(kind)).value?.ids ?? const <String>[];
    final visible = kind == 'movie'
        ? ref.watch(_movieHistoryRowsProvider).ids
        : ids;
    final every = visible.isNotEmpty && visible.every(selected.contains);
    final label = kind == 'movie' ? '影片' : '帖子';
    return PopScope(
      canPop: kind == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && managing != null) exit();
      },
      child: SettingsDetailScope(
        hideHeader: kind == null && SettingsDetailScope.hidesHeader(context),
        onBack: SettingsDetailScope.backAction(context),
        child: PageFrame(
          title: kind == null ? '浏览历史' : '已选 ${selected.length} 项',
          leading: kind == null
              ? null
              : IconButton(
                  tooltip: '退出管理',
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                  ),
                  onPressed: busy ? null : exit,
                  icon: const Icon(FLucideIcons.x),
                ),
          actions: [
            if (kind != null)
              TextButton(
                onPressed: busy || visible.isEmpty
                    ? null
                    : () => setState(() {
                        selected.clear();
                        if (!every) selected.addAll(visible);
                      }),
                style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                child: Text(every ? '取消全选' : '全选'),
              ),
          ],
          bottom: kind == null ? centerTabs(['影片', '帖子']) : null,
          child: Column(
            children: [
              Expanded(
                child: TabBarView(
                  physics: kind == null
                      ? null
                      : const NeverScrollableScrollPhysics(),
                  children: [
                    for (final tab in kinds)
                      HistoryList(
                        kind: tab,
                        selected: kind == tab ? selected : null,
                        onStart: (id) => start(tab, id),
                        onToggle: toggle,
                      ),
                  ],
                ),
              ),
              if (kind != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: colors.border, width: .6),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 20, 16),
                    child: OverflowBar(
                      alignment: MainAxisAlignment.spaceBetween,
                      overflowAlignment: OverflowBarAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: busy || ids.isEmpty
                              ? null
                              : () => remove(ids, all: true),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.foreground,
                            minimumSize: const Size(48, 48),
                          ),
                          icon: const Icon(FLucideIcons.trash2, size: 18),
                          label: Text('清空$label历史'),
                        ),
                        FilledButton(
                          onPressed: busy || selected.isEmpty || visible.isEmpty
                              ? null
                              : () => remove(visible),
                          style: FilledButton.styleFrom(
                            foregroundColor: colors.primaryForeground,
                            backgroundColor: colors.primary,
                            minimumSize: const Size(104, 48),
                          ),
                          child: const Text('移除所选'),
                        ),
                      ],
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

final postReadingPositionsProvider =
    FutureProvider.autoDispose<Map<String, int>>((ref) async {
      // Ignore loading transitions that retain the previous history. Opening
      // an empty history must not read or decode saved positions.
      final history = ref.watch(
        browsingProvider('post').select((state) => state.value),
      );
      if (history == null || history.ids.isEmpty) return {};
      const prefix = 'forum-reading/';
      final values = await ref.read(localStoreProvider).records(prefix);
      final result = <String, int>{};
      for (final entry in values.entries) {
        final id = entry.key.substring(prefix.length);
        if (!history.contains(id)) continue;
        try {
          final value = jsonDecode(entry.value) as Map<String, dynamic>;
          final floor = value['floor'];
          if (floor is int && floor > 0 && value['pid'] is String) {
            result[id] = floor;
          }
        } on Object {
          /* Older or damaged positions do not invent floor numbers. */
        }
      }
      return result;
    });

class HistoryList extends ConsumerWidget {
  const HistoryList({
    super.key,
    required this.kind,
    this.selected,
    this.onStart,
    this.onToggle,
  });
  final String kind;
  final Set<String>? selected;
  final ValueChanged<String>? onStart, onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final posts = kind == 'post'
        ? ref.watch(historySummariesProvider('post')).value
        : null;
    final positions = kind == 'post'
        ? ref.watch(postReadingPositionsProvider).value
        : null;
    final editing = selected != null;
    final list = ref
        .watch(browsingProvider(kind))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: StatusView(
              message: '历史读取失败',
              action: '重试',
              onAction: () => ref.invalidate(browsingProvider(kind)),
            ),
          ),
          data: (history) {
            final ids = history.ids;
            if (ids.isEmpty) {
              return const Center(child: StatusView(message: '还没有浏览历史'));
            }
            if (kind == 'movie') {
              return _MovieHistoryGrid(
                history: history,
                selected: selected,
                onToggle: editing ? onToggle : null,
                onStart: editing ? null : onStart,
              );
            }
            return ListView.builder(
              key: PageStorageKey('history-$kind'),
              padding: const EdgeInsets.only(top: 4, bottom: 80),
              itemCount: ids.length,
              itemBuilder: (context, i) {
                final id = ids[i];
                final item = posts?[id];
                final checked = selected?.contains(id) ?? false;
                final action = editing
                    ? SizedBox.square(
                        dimension: CardAffordance.actionExtent,
                        child: Center(
                          child: CardSelectionMark(selected: checked),
                        ),
                      )
                    : _HistoryMenu(kind: kind, id: id, item: item);
                return Semantics(
                  selected: editing ? checked : null,
                  child: GestureDetector(
                    onLongPress: editing || onStart == null
                        ? null
                        : () => onStart!(id),
                    child: item == null
                        ? PostCard(
                            selected: checked,
                            onTap: () {
                              if (editing) onToggle!(id);
                            },
                            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                            child: Row(
                              children: [
                                const Expanded(child: Text('内容不可用')),
                                action,
                              ],
                            ),
                          )
                        : PostTile(
                            item: item,
                            selected: checked,
                            historyAction: action,
                            managing: editing,
                            readingPosition: positions?[id],
                            onTap: editing
                                ? () => onToggle!(id)
                                : () async {
                                    FocusManager.instance.primaryFocus
                                        ?.unfocus();
                                    await context.push(
                                      '/post/$id',
                                      extra: item,
                                    );
                                    if (context.mounted) {
                                      ref.invalidate(
                                        postReadingPositionsProvider,
                                      );
                                    }
                                  },
                          ),
                  ),
                );
              },
            );
          },
        );
    return kind == 'post' ? PostListSurface(child: list) : list;
  }
}

class _HistoryMenu extends ConsumerWidget {
  const _HistoryMenu({
    required this.kind,
    required this.id,
    required this.item,
  });
  final String kind, id;
  final CatalogItem? item;

  @override
  Widget build(BuildContext context, WidgetRef ref) => CardActionButton(
    label: '历史操作',
    onPressed: () async {
      try {
        await showHistoryCardMenu(
          context,
          onOpen: item == null ? null : () => openItem(context, item!),
          onRemove: () async {
            await ref.read(localStoreProvider).removeHistory(kind, id: id);
            if (context.mounted) ref.invalidate(browsingProvider(kind));
          },
        );
      } catch (_) {
        if (context.mounted) inform(context, '删除未完成，请重试');
      }
    },
  );
}

final cacheBytesProvider = FutureProvider.autoDispose<int>(
  (ref) async =>
      (await ref.read(diskCacheProvider)?.size() ?? 0) +
      await ref.read(platformActionsProvider).cacheBytes(),
);

final _savedSummariesProvider = Provider.autoDispose
    .family<SavedSummaryCache, String>((ref, kind) => SavedSummaryCache());

final historySummariesProvider = FutureProvider.autoDispose
    .family<Map<String, CatalogItem>, String>((ref, kind) async {
      final history = ref.watch(
        browsingProvider(kind).select((value) => value.value),
      );
      if (history == null || history.ids.isEmpty) return {};
      if (history.ids.any(isSupplementCatalogId)) {
        ref.watch(supplementStatusProvider);
      }
      final decoded = ref.watch(_savedSummariesProvider(kind));
      decoded.retain(
        history.times.isEmpty ? history.contains : history.times.containsKey,
      );
      final items = await ref
          .watch(catalogProvider)
          .summaries(history.ids, decoded: decoded);
      return {for (final item in items) item.id: item};
    }, retry: (_, _) => null);

final _movieHistoryRowsProvider = Provider.autoDispose((ref) {
  final history = ref.watch(browsingProvider('movie').select((v) => v.value));
  final saved = ref.watch(historySummariesProvider('movie'));
  // Dependency reloads retain the previous value inside AsyncLoading. Keep
  // it for the surviving IDs until the read completes, never after an error.
  final summaries = saved.hasError ? null : saved.value;
  final hideSupplement =
      saved.isLoading && !ref.watch(supplementAvailableProvider);
  final visible = <String>[];
  final items = <String, CatalogItem>{};
  for (final id in history?.ids ?? const <String>[]) {
    final item = hideSupplement && isSupplementCatalogId(id)
        ? null
        : summaries?[id];
    if (item != null) {
      if (isRemovedOnlineContent(item)) continue;
      items[id] = item;
    }
    visible.add(id);
  }
  return (
    ids: visible,
    summaries: items,
    loading: saved.isLoading && !saved.hasValue,
  );
});

class _MovieHistoryGrid extends ConsumerStatefulWidget {
  const _MovieHistoryGrid({
    required this.history,
    this.selected,
    this.onToggle,
    this.onStart,
  });
  final BrowsingHistory history;
  final Set<String>? selected;
  final ValueChanged<String>? onToggle, onStart;
  @override
  ConsumerState<_MovieHistoryGrid> createState() => _MovieHistoryGridState();
}

class _MovieHistoryGridState extends ConsumerState<_MovieHistoryGrid> {
  Object? _layout;
  MovieGridMetrics? _metrics;
  late List<MovieCardContent> _contents;

  @override
  Widget build(BuildContext context) {
    final size = ref.watch(movieCardSizeProvider);
    final times = widget.history.times;
    final rows = ref.watch(_movieHistoryRowsProvider);
    // Keep the existing loader through the initial local summary read rather
    // than laying out a full grid of unavailable cards for a single frame.
    if (rows.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final summaries = rows.summaries;
    final showSource = ref.watch(supplementAvailableProvider);
    final visibleIds = rows.ids;
    final selected = widget.selected,
        onToggle = widget.onToggle,
        onStart = widget.onStart;
    return ScrollToTop(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Selecting a card changes its affordance, not its size.
          final key = (
            visibleIds,
            times,
            summaries,
            showSource,
            DateTime.now().year,
            constraints.maxWidth,
            size,
            movieTablet(context),
            MediaQuery.textScalerOf(context),
            Directionality.of(context),
            Theme.of(context).textTheme.bodyMedium,
          );
          if (_layout != key) {
            _contents = [
              for (final id in visibleIds)
                MovieCardContent(
                  // Keep the same cell height when the menu becomes a check mark.
                  hasAction: true,
                  title: summaries[id]?.displayTitle ?? '内容不可用',
                  code: summaries[id]?.movieCode,
                  date: summaries[id]?.releaseDate,
                  tags: [
                    ...?summaries[id]?.resourceTags,
                    if (showSource && catalogSource(id) != null)
                      catalogSource(id)!,
                  ],
                  history: times[id] == null
                      ? null
                      : movieHistoryTime(times[id]!, compact: true),
                ),
            ];
            _metrics = MovieGridMetrics(
              context,
              constraints.maxWidth,
              size,
              contents: _contents,
              ids: visibleIds,
              previous: _metrics,
            );
            _layout = key;
          }
          final contents = _contents;
          return GridView.builder(
            key: const PageStorageKey('history-movie'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
            gridDelegate: _metrics!.delegate,
            itemCount: visibleIds.length,
            itemBuilder: (context, index) {
              final id = visibleIds[index];
              final item = summaries[id];
              return MovieCard(
                key: ValueKey(id),
                id: id,
                content: contents[index],
                poster: item?.coverUrl != null && item?.pageUrl != null
                    ? CatalogImage(
                        url: item!.coverUrl!,
                        referer: item.pageUrl!,
                        aspectRatio: null,
                        fit: BoxFit.cover,
                        borderRadius: BorderRadius.zero,
                        backgroundColor: context.theme.colors.background,
                      )
                    : Center(
                        child: Icon(
                          FLucideIcons.imageOff,
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                selected: selected?.contains(id),
                onTap: onToggle != null
                    ? () => onToggle(id)
                    : item == null
                    ? null
                    : () => openItem(context, item),
                onLongPress: onStart == null ? null : () => onStart(id),
                metadataAction: selected == null
                    ? _HistoryMenu(kind: 'movie', id: id, item: item)
                    : null,
              );
            },
          );
        },
      ),
    );
  }
}

class CachePage extends ConsumerStatefulWidget {
  const CachePage({super.key});
  @override
  ConsumerState<CachePage> createState() => _CachePageState();
}

class _CachePageState extends ConsumerState<CachePage> {
  late int limit = (ref.read(preferencesProvider).getInt('cache.limitGb') ?? 1)
      .clamp(1, 10);
  bool saving = false;
  Future<void> saveLimit() async {
    if (saving) return;
    final selected = limit;
    final prefs = ref.read(preferencesProvider);
    final cache = ref.read(diskCacheProvider);
    final previous = (prefs.getInt('cache.limitGb') ?? 1).clamp(1, 10);
    var persisted = false;
    setState(() => saving = true);
    try {
      if (!await prefs.setInt('cache.limitGb', selected)) {
        throw StateError('Cannot save cache limit');
      }
      persisted = true;
      await cache?.resize(selected * cacheGigabyte);
      if (mounted) ref.invalidate(cacheBytesProvider);
      if (mounted) {
        inform(context, '缓存上限已设为 $selected GB', kind: AppFeedbackKind.success);
      }
    } catch (_) {
      if (mounted) {
        if (!persisted) setState(() => limit = previous);
        inform(context, persisted ? '上限已保存，部分缓存未清理，请重试' : '缓存上限未能保存，请重试');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      appBarTheme: Theme.of(context).appBarTheme.copyWith(
        systemOverlayStyle:
            context.theme.colors.background.computeLuminance() < .5
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
      ),
    ),
    child: PageFrame(
      title: '缓存管理',
      maxWidth: 680,
      child: SettingsBody(
        children: [
          SettingsGroup(
            title: '最大缓存空间',
            children: [
              SettingsRow(title: '空间上限', value: '$limit GB'),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: FSlider(
                  key: const ValueKey('cache-limit-slider'),
                  enabled: !saving,
                  // The filled track otherwise paints over Forui's discrete dots.
                  style: FSliderStyleDelta.delta(
                    activeColor: FVariants.all(Colors.transparent),
                  ),
                  label: const Text('调整缓存容量'),
                  control: FSliderControl.liftedDiscrete(
                    value: FSliderValue(max: (limit - 1) / 9),
                    onChange: (value) =>
                        setState(() => limit = (value.max * 9).round() + 1),
                  ),
                  marks: [
                    for (var i = 0; i < 10; i++) FSliderMark(value: i / 9),
                  ],
                  trackHitRegionCrossExtent: 48,
                  tooltipControls: const FSliderTooltipControls.disabled(),
                  semanticValueFormatterCallback: (value) =>
                      '${(value * 9).round() + 1} GB',
                  onEnd: (_) => saveLimit(),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Text('1 GB'), Text('10 GB')],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Text('默认 1 GB。空间不足时优先清理最近较少使用的内容；降低上限会立即清理超出部分。'),
              ),
            ],
          ),
          SettingsGroup(
            title: '已用缓存空间',
            children: [
              ref
                  .watch(cacheBytesProvider)
                  .when(
                    loading: () =>
                        const SettingsRow(title: '可清理空间', value: '正在读取…'),
                    error: (_, _) =>
                        const SettingsRow(title: '可清理空间', value: '当前平台暂不可读取'),
                    data: (bytes) => SettingsRow(
                      title: '可清理空间',
                      value: bytes == 0
                          ? '0 B'
                          : bytes < 1024
                          ? '$bytes B'
                          : bytes < 1024 * 1024
                          ? '${(bytes / 1024).toStringAsFixed(1)} KB'
                          : bytes >= cacheGigabyte
                          ? '${(bytes / cacheGigabyte).toStringAsFixed(2)} GB'
                          : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
                    ),
                  ),
              const SettingsRow(
                title: '清理范围',
                subtitle: '图片、资料、列表与帖子快照，以及临时文件。图片收藏、其他收藏、登录状态、历史和草稿均保留。',
              ),
            ],
          ),
          AsyncButton(
            label: '清理缓存',
            action: () async {
              final updates = ref.read(appUpdateProvider.notifier);
              final cache = ref.read(diskCacheProvider);
              final platform = ref.read(platformActionsProvider);
              await updates.stopForCacheClear();
              await cache?.clear();
              await platform.clearCache();
              PaintingBinding.instance.imageCache.clear();
              if (!mounted) return;
              ref.invalidate(catalogImageProvider);
              ref.invalidate(forumImageProvider);
              ref.invalidate(imageRetentionProvider);
              ref.invalidate(cacheBytesProvider);
              if (context.mounted) {
                inform(context, '缓存已清理', kind: AppFeedbackKind.success);
              }
            },
          ),
          if (ref.watch(profileProvider).asData?.value.signedIn == true) ...[
            const SizedBox(height: 24),
            SettingsGroup(
              children: [
                SettingsRow(
                  title: '管理草稿',
                  icon: FLucideIcons.filePenLine,
                  onTap: () => context.push('/me/drafts'),
                ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
