import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../resource_search/resource_search_controller.dart';
import '../resource_search/resource_search_repository.dart';
import '../../shared/data/movie_resources.dart';
import '../../shared/data/platform_actions.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/copy_feedback.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/app_feedback.dart';
import 'movie_detail_layout.dart';

/// Starts its one request when the existing detail reaches the resource area.
class MovieResourcesSliver extends ConsumerStatefulWidget {
  const MovieResourcesSliver({super.key, required this.movie});
  final CatalogItem movie;
  @override
  ConsumerState<MovieResourcesSliver> createState() =>
      MovieResourcesSliverState();
}

class MovieResourcesSliverState extends ConsumerState<MovieResourcesSliver> {
  Future<List<MovieResource>>? request;
  bool hd = false, subtitles = false;
  bool nearEnd = false, gestureUsed = false;
  ResourceSearchController? fallback;
  int generation = 0;

  void changed() {
    if (mounted) setState(() {});
  }

  Future<List<MovieResource>> load() async {
    final epoch = generation;
    final movie = widget.movie;
    final result = uniqueMovieResources(
      await ref.read(catalogProvider).fetchResources(movie),
    );
    if (mounted &&
        epoch == generation &&
        result.isEmpty &&
        movie.kind == ContentKind.movie &&
        (movie.isRemoteMovie || isSupplementCatalogId(movie.id))) {
      fallback = ResourceSearchController(
        ref.read(resourceSearchRepositoryProvider),
        movie,
      )..addListener(changed);
      unawaited(fallback!.start());
    }
    return result;
  }

  @override
  void didUpdateWidget(covariant MovieResourcesSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.movie.id != widget.movie.id) {
      generation++;
      fallback?.dispose();
      fallback = null;
      request = null;
      hd = false;
      subtitles = false;
      nearEnd = false;
    }
  }

  @override
  void dispose() {
    generation++;
    fallback?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      if (request == null && constraints.remainingCacheExtent > 0) {
        request = load();
      }
      if (request == null) {
        return const SliverToBoxAdapter(child: SizedBox(height: 180));
      }
      return FutureBuilder<List<MovieResource>>(
        future: request,
        builder: (context, snapshot) {
          final extra = fallback?.visibleResults ?? <AggregatedResource>[];
          final all = snapshot.data?.isEmpty == true && fallback != null
              ? extra.map((r) => r.resource).toList()
              : snapshot.data ?? const <MovieResource>[];
          final resources = all
              .where(
                (item) =>
                    (!hd || item.tags.contains('高清')) &&
                    (!subtitles || item.tags.contains('字幕')),
              )
              .toList();
          return SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: MovieDetailInset(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          const Expanded(child: MovieDetailHeading('资源')),
                          if (snapshot.hasData &&
                              (fallback == null ||
                                  all.isNotEmpty ||
                                  !fallback!.busy))
                            Text(
                              hd || subtitles
                                  ? '${resources.length} / ${all.length} 项'
                                  : '${all.length} 项',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.theme.colors.mutedForeground,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (snapshot.hasData &&
                          all.isNotEmpty &&
                          fallback == null)
                        Wrap(
                          spacing: 8,
                          children: [
                            ContentTag.resource(
                              label: '高清',
                              selected: hd,
                              onPressed: () => setState(() => hd = !hd),
                            ),
                            ContentTag.resource(
                              label: '字幕',
                              selected: subtitles,
                              onPressed: () =>
                                  setState(() => subtitles = !subtitles),
                            ),
                            if (hd || subtitles)
                              TextButton(
                                onPressed: () => setState(() {
                                  hd = false;
                                  subtitles = false;
                                }),
                                child: const Text('重置'),
                              ),
                          ],
                        ),
                      Divider(height: 1, color: context.theme.colors.border),
                    ],
                  ),
                ),
              ),
              if (snapshot.connectionState != ConnectionState.done)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (snapshot.hasError)
                SliverToBoxAdapter(
                  child: _resourceWidth(
                    ReadFailureNotice(
                      error: snapshot.error!,
                      revision: request,
                      message: '资源加载失败，可下拉重试',
                    ),
                  ),
                )
              else if (all.isEmpty && fallback == null)
                SliverToBoxAdapter(
                  child: _resourceWidth(const StatusView(message: '暂时没有可用资源')),
                )
              else if (resources.isEmpty && fallback == null)
                SliverToBoxAdapter(
                  child: _resourceWidth(
                    StatusView(
                      message: '没有符合条件的资源',
                      action: '显示全部',
                      onAction: () => setState(() {
                        hd = false;
                        subtitles = false;
                      }),
                    ),
                  ),
                )
              else ...[
                SliverList.builder(
                  itemCount: resources.length,
                  itemBuilder: (context, index) {
                    final resource = resources[index];
                    return _resourceWidth(
                      _ResourceTile(
                        key: ValueKey(resource.magnet),
                        resource: resource,
                      ),
                    );
                  },
                ),
                if (fallback != null) _fallbackFooter(),
              ],
            ],
          );
        },
      );
    },
  );

  void handleScroll(ScrollNotification notification) {
    if (notification.depth != 0) return;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      gestureUsed = false;
    }
    final delta = switch (notification) {
      ScrollUpdateNotification(:final dragDetails, :final scrollDelta)
          when dragDetails != null =>
        scrollDelta ?? 0,
      OverscrollNotification(:final dragDetails, :final overscroll)
          when dragDetails != null =>
        overscroll,
      _ => 0.0,
    };
    if (gestureUsed || delta == 0) return;
    if (delta > 0 &&
        nearEnd &&
        fallback != null &&
        !fallback!.busy &&
        fallback!.hasMore) {
      gestureUsed = true;
      unawaited(fallback!.more());
    } else if (delta < 0 && (nearEnd || _resourceVisible())) {
      if (fallback?.hasFailures == true && !fallback!.busy) {
        gestureUsed = true;
        unawaited(fallback!.retry());
      } else if (fallback == null && request != null) {
        // A successful primary list is never re-requested by this gesture.
        final epoch = generation;
        unawaited(
          request!.then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {
              if (mounted && generation == epoch && !gestureUsed) {
                gestureUsed = true;
                setState(() {
                  request = load();
                });
              }
            },
          ),
        );
      }
    }
  }

  bool _resourceVisible() {
    final sliver = context.findRenderObject();
    return sliver is RenderSliver &&
        sliver.attached &&
        (sliver.geometry?.paintExtent ?? 0) > 0;
  }

  Widget _fallbackFooter() => SliverLayoutBuilder(
    builder: (context, constraints) {
      nearEnd =
          constraints.remainingPaintExtent > 0 && constraints.scrollOffset == 0;
      final search = fallback!;
      final empty = search.visibleResults.isEmpty;
      if (!search.busy && !search.hasFailures && !empty) {
        return const SliverToBoxAdapter(child: SizedBox(height: 1));
      }
      return SliverToBoxAdapter(
        child: MovieDetailInset(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: search.busy
                ? const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : search.hasFailures
                ? Text(
                    empty ? '资源加载失败，可下拉重试' : '部分资源加载失败，可下拉重试',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.theme.colors.mutedForeground,
                    ),
                  )
                : empty
                ? const StatusView(message: '暂时没有可用资源')
                : const SizedBox(height: 16),
          ),
        ),
      );
    },
  );
}

Widget _resourceWidth(Widget child) => MovieDetailInset(child: child);

class _ResourceTile extends ConsumerStatefulWidget {
  const _ResourceTile({super.key, required this.resource});
  final MovieResource resource;
  @override
  ConsumerState<_ResourceTile> createState() => _ResourceTileState();
}

class _ResourceTileState extends ConsumerState<_ResourceTile> {
  bool busy = false;
  Future<void> act({required bool copy}) async {
    if (busy) return;
    setState(() => busy = true);
    String? message;
    try {
      if (copy) {
        await copyText(context, widget.resource.magnet);
      } else {
        await ref
            .read(platformActionsProvider)
            .openMagnet(widget.resource.magnet);
      }
    } on MissingPluginException {
      message = copy ? '复制失败，请重试' : '当前平台暂不支持打开磁力链接，可先复制';
    } on PlatformException catch (error) {
      message = copy
          ? '复制失败，请重试'
          : error.code == 'no_handler'
          ? '未找到可处理磁力链接的应用，可先复制链接'
          : '无法打开应用，请重试或复制链接';
    } catch (_) {
      message = copy ? '复制失败，请重试' : '无法打开应用，请重试或复制链接';
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (message != null) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final resource = widget.resource;
    final metadata = [
      ?resource.size,
      ?resource.date,
      ...resource.tags,
    ].join('  ·  ');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.theme.colors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  resource.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                if (metadata.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    metadata,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.theme.colors.mutedForeground,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '复制磁力',
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            visualDensity: VisualDensity.standard,
            onPressed: busy ? null : () => act(copy: true),
            icon: const Icon(FLucideIcons.copy, size: 20),
          ),
          IconButton(
            tooltip: '打开应用',
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            visualDensity: VisualDensity.standard,
            onPressed: busy ? null : () => act(copy: false),
            icon: const Icon(FLucideIcons.externalLink, size: 20),
          ),
        ],
      ),
    );
  }
}
