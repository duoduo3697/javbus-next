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
                            final remove = IconButton(
                              tooltip: '删除这条历史',
                              icon: const Icon(FLucideIcons.x, size: 18),
                              onPressed: () async {
                                try {
                                  await ref
                                      .read(localStoreProvider)
                                      .removeHistory(kind, id: ids[i]);
                                  ref.invalidate(browsingProvider(kind));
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
  const _MovieHistoryGrid({required this.ids});
  final List<String> ids;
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
              onTap: item == null ? null : () => openItem(context, item),
              trailing: IconButton(
                tooltip: '删除这条历史',
                icon: const Icon(FLucideIcons.x, size: 18),
                onPressed: () async {
                  try {
                    await ref
                        .read(localStoreProvider)
                        .removeHistory('movie', id: id);
                    ref.invalidate(browsingProvider('movie'));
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
      if (mounted) inform(context, '缓存上限已设为 $selected GB');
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
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          SectionCard(
            title: '最大缓存空间',
            children: [
              InfoRow('空间上限', '$limit GB'),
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
          const SizedBox(height: 24),
          SectionCard(
            title: '已用缓存空间',
            children: [
              ref
                  .watch(cacheBytesProvider)
                  .when(
                    loading: () => const InfoRow('可清理空间', '正在读取…'),
                    error: (_, _) => const InfoRow('可清理空间', '当前平台暂不可读取'),
                    data: (bytes) => InfoRow(
                      '可清理空间',
                      bytes == 0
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
              const InfoRow(
                '清理范围',
                '图片、资料、列表与帖子快照，以及临时文件。图片收藏、其他收藏、登录状态、历史和草稿均保留。',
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
              if (context.mounted) inform(context, '缓存已清理');
            },
          ),
          const SizedBox(height: 24),
          ListTile(
            title: const Text('管理浏览历史'),
            trailing: const Icon(FLucideIcons.chevronRight),
            onTap: () => context.push('/me/history'),
          ),
          if (ref.watch(profileProvider).asData?.value.signedIn == true)
            ListTile(
              title: const Text('管理草稿'),
              trailing: const Icon(FLucideIcons.chevronRight),
              onTap: () => context.push('/me/drafts'),
            ),
        ],
      ),
    ),
  );
}
