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
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: PageFrame(
      title: '浏览历史',
      bottom: centerTabs(['影片', '帖子']),
      child: const TabBarView(
        children: [
          HistoryList(kind: 'movie'),
          HistoryList(kind: 'post'),
        ],
      ),
    ),
  );
}

final postReadingPositionsProvider =
    FutureProvider.autoDispose<Map<String, int>>((ref) async {
      ref.watch(browsingProvider('post'));
      final values = await ref
          .read(localStoreProvider)
          .records('forum-reading/');
      final result = <String, int>{};
      for (final entry in values.entries) {
        try {
          final value = jsonDecode(entry.value) as Map<String, dynamic>;
          final floor = value['floor'];
          if (floor is int && floor > 0 && value['pid'] is String) {
            result[entry.key.substring('forum-reading/'.length)] = floor;
          }
        } on Object {
          /* Older or damaged positions do not invent floor numbers. */
        }
      }
      return result;
    });

class HistoryList extends ConsumerWidget {
  const HistoryList({super.key, required this.kind});
  final String kind;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final positions = kind == 'post'
        ? ref.watch(postReadingPositionsProvider).asData?.value ??
              <String, int>{}
        : <String, int>{};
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
          data: (ids) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '最近 ${ids.length} 条',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.theme.colors.mutedForeground,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: ids.isEmpty
                          ? null
                          : () =>
                                Navigator.of(context, rootNavigator: true).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        _HistorySelectionPage(kind: kind),
                                  ),
                                ),
                      child: const Text('管理'),
                    ),
                    TextButton(
                      onPressed: ids.isEmpty
                          ? null
                          : () async {
                              if (!await confirm(
                                context,
                                '清空当前历史？',
                                '仅清理${kind == 'movie' ? '影片' : '帖子'}浏览历史及对应阅读位置，收藏和草稿保留。',
                              )) {
                                return;
                              }
                              try {
                                await ref
                                    .read(localStoreProvider)
                                    .removeHistory(kind);
                                ref.invalidate(browsingProvider(kind));
                              } catch (_) {
                                if (context.mounted) {
                                  inform(context, '清理未完成，请重试');
                                }
                              }
                            },
                      child: const Text('清空本类'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ids.isEmpty
                    ? const Center(child: StatusView(message: '还没有浏览历史'))
                    : kind == 'movie'
                    ? _MovieHistoryGrid(ids: ids)
                    : ScrollToTop(
                        child: ListView.builder(
                          key: PageStorageKey('history-$kind'),
                          padding: const EdgeInsets.only(bottom: 80),
                          itemCount: ids.length,
                          itemBuilder: (context, i) {
                            final item = ref
                                .watch(catalogSummaryProvider(ids[i]))
                                .asData
                                ?.value;
                            final remove = CardActionButton(
                              label: '历史操作',
                              onPressed: () async {
                                try {
                                  await showHistoryCardMenu(
                                    context,
                                    onOpen: item == null
                                        ? null
                                        : () => openItem(context, item),
                                    onRemove: () async {
                                      await ref
                                          .read(localStoreProvider)
                                          .removeHistory(kind, id: ids[i]);
                                      if (context.mounted) {
                                        ref.invalidate(browsingProvider(kind));
                                      }
                                    },
                                  );
                                } catch (_) {
                                  if (context.mounted) {
                                    inform(context, '删除未完成，请重试');
                                  }
                                }
                              },
                            );
                            if (kind == 'post' && item != null) {
                              return PostTile(
                                item: item,
                                trailing: remove,
                                readingPosition: positions[item.id] == null
                                    ? null
                                    : '#${positions[item.id]}',
                                onTap: () async {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  await context.push('/post/${item.id}');
                                  if (context.mounted) {
                                    ref.invalidate(
                                      postReadingPositionsProvider,
                                    );
                                  }
                                },
                              );
                            }
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                              title: Text(
                                item?.title ?? '内容不可用',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: const Text('本机浏览记录'),
                              trailing: remove,
                              onTap: item == null
                                  ? null
                                  : () => openItem(context, item),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        );
    return kind == 'post' ? PostListSurface(child: list) : list;
  }
}

class _HistorySelectionPage extends ConsumerStatefulWidget {
  const _HistorySelectionPage({required this.kind});
  final String kind;
  @override
  ConsumerState<_HistorySelectionPage> createState() =>
      _HistorySelectionPageState();
}

class _HistorySelectionPageState extends ConsumerState<_HistorySelectionPage> {
  final selected = <String>{};
  bool busy = false;
  void toggle(String id) {
    if (busy) return;
    setState(() {
      if (!selected.remove(id)) selected.add(id);
    });
  }

  Future<void> remove(List<String> ids) async {
    final targets = ids.where(selected.contains).toList();
    if (targets.isEmpty || busy) return;
    if (!await confirm(
      context,
      '移除 ${targets.length} 条历史？',
      '仅移除选中的历史及对应阅读位置，收藏和草稿保留。',
      action: '移除',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    var done = 0;
    try {
      for (final id in targets) {
        await ref.read(localStoreProvider).removeHistory(widget.kind, id: id);
        selected.remove(id);
        done++;
      }
    } catch (_) {
      if (mounted) {
        inform(context, done == 0 ? '移除未完成，请重试' : '已移除 $done 条，剩余记录保留，请重试');
      }
    } finally {
      if (mounted) {
        ref.invalidate(browsingProvider(widget.kind));
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(browsingProvider(widget.kind));
    final ids = history.asData?.value ?? <String>[];
    if (history is AsyncData<List<String>>) selected.retainAll(ids);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('管理历史'),
          actions: [
            TextButton(
              onPressed: busy || ids.isEmpty
                  ? null
                  : () => setState(() {
                      if (selected.length == ids.length) {
                        selected.clear();
                      } else {
                        selected.addAll(ids);
                      }
                    }),
              child: Text(
                selected.length == ids.length && ids.isNotEmpty ? '取消全选' : '全选',
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: history.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (_, _) => StatusView(
                  message: '历史读取失败',
                  action: '重试',
                  onAction: () => ref.invalidate(browsingProvider(widget.kind)),
                ),
                data: (ids) => ids.isEmpty
                    ? const Center(child: Text('还没有浏览历史'))
                    : widget.kind == 'movie'
                    ? _MovieHistoryGrid(
                        ids: ids,
                        selected: selected,
                        onToggle: toggle,
                      )
                    : PostListSurface(
                        child: ListView.builder(
                          itemCount: ids.length,
                          itemBuilder: (context, index) {
                            final id = ids[index];
                            final item = ref
                                .watch(catalogSummaryProvider(id))
                                .asData
                                ?.value;
                            if (item == null) {
                              return Material(
                                color: context.theme.colors.card,
                                child: ListTile(
                                  title: const Text('内容不可用'),
                                  onTap: () => toggle(id),
                                  trailing: CardSelectionMark(
                                    selected: selected.contains(id),
                                  ),
                                ),
                              );
                            }
                            return PostTile(
                              item: item,
                              selected: selected.contains(id),
                              onTap: () => toggle(id),
                              trailing: CardSelectionMark(
                                selected: selected.contains(id),
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text('已选 ${selected.length} 项'),
                      ),
                    ),
                    FilledButton(
                      onPressed: busy || ids.isEmpty || selected.isEmpty
                          ? null
                          : () => remove(ids),
                      style: FilledButton.styleFrom(
                        foregroundColor: context.theme.colors.primaryForeground,
                        backgroundColor: context.theme.colors.primary,
                        minimumSize: const Size(84, 48),
                      ),
                      child: const Text('移除记录'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final cacheBytesProvider = FutureProvider.autoDispose<int>(
  (ref) async =>
      (await ref.read(diskCacheProvider)?.size() ?? 0) +
      await ref.read(platformActionsProvider).cacheBytes(),
);

final _historyTimesProvider =
    FutureProvider.family<Map<String, DateTime>, String>((ref, kind) {
      ref.watch(browsingProvider(kind));
      return ref.read(localStoreProvider).historyTimes(kind);
    });

final _movieHistorySummariesProvider = FutureProvider.autoDispose
    .family<Map<String, CatalogItem>, String>((ref, key) async {
      final current = ref.watch(
        browsingProvider('movie').select((value) => value.value),
      );
      if (current != null && jsonEncode(current) != key) return {};
      final items = await ref
          .watch(catalogProvider)
          .summaries((jsonDecode(key) as List).cast<String>());
      return {for (final item in items) item.id: item};
    });

class _MovieHistoryGrid extends ConsumerWidget {
  const _MovieHistoryGrid({required this.ids, this.selected, this.onToggle});
  final List<String> ids;
  final Set<String>? selected;
  final ValueChanged<String>? onToggle;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = ref.watch(movieCardSizeProvider);
    final times = ref.watch(_historyTimesProvider('movie')).asData?.value ?? {};
    final summaries =
        ref
            .watch(_movieHistorySummariesProvider(jsonEncode(ids)))
            .asData
            ?.value ??
        {};
    final showSource = ref.watch(supplementAvailableProvider);
    final visibleIds = ids
        .where(
          (id) =>
              summaries[id] == null || !isRemovedOnlineContent(summaries[id]!),
        )
        .toList();
    final contents = [
      for (final id in visibleIds)
        MovieCardContent(
          hasAction: selected == null,
          title: summaries[id]?.displayTitle ?? '内容不可用',
          code: summaries[id]?.movieCode,
          date: summaries[id]?.releaseDate,
          tags: [
            ...?summaries[id]?.resourceTags,
            if (showSource && catalogSource(id) != null) catalogSource(id)!,
          ],
          history: times[id] == null ? null : movieHistoryTime(times[id]!),
        ),
    ];
    return ScrollToTop(
      child: LayoutBuilder(
        builder: (context, constraints) => GridView.builder(
          key: const PageStorageKey('history-movie'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
          gridDelegate: MovieGridMetrics(
            context,
            constraints.maxWidth,
            size,
            contents: contents,
          ).delegate,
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
                  ? () => onToggle!(id)
                  : item == null
                  ? null
                  : () => openItem(context, item),
              metadataAction: CardActionButton(
                label: '历史操作',
                onPressed: () async {
                  try {
                    await showHistoryCardMenu(
                      context,
                      onOpen: item == null
                          ? null
                          : () => openItem(context, item),
                      onRemove: () async {
                        await ref
                            .read(localStoreProvider)
                            .removeHistory('movie', id: id);
                        if (context.mounted) {
                          ref.invalidate(browsingProvider('movie'));
                        }
                      },
                    );
                  } catch (_) {
                    if (context.mounted) inform(context, '删除未完成，请重试');
                  }
                },
              ),
            );
          },
        ),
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
