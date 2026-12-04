import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/content_widgets.dart';
import '../profile/profile_repository.dart';
import 'movie_resources.dart';

class DetailPage extends ConsumerStatefulWidget {
  const DetailPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends ConsumerState<DetailPage> {
  ProviderSubscription<AsyncValue<CatalogItem?>>? subscription;
  bool visited = false;
  @override
  void initState() {
    super.initState();
    observe();
  }

  @override
  void didUpdateWidget(DetailPage old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) observe();
  }

  void observe() {
    subscription?.close();
    visited = false;
    subscription = ref.listenManual(catalogDetailProvider(widget.id), (
      _,
      next,
    ) {
      final item = next.asData?.value;
      if (item != null) {
        unawaited(
          ref
              .read(favoritesProvider.notifier)
              .observe(item)
              .catchError((Object _) {}),
        );
      }
      if (item?.kind == ContentKind.movie && !visited) {
        visited = true;
        unawaited(recordVisit(item!));
      }
    }, fireImmediately: true);
  }

  Future<void> recordVisit(CatalogItem item) async {
    try {
      await ref.read(localStoreProvider).visit(item.id, 'movie', summary: item);
      if (mounted) {
        ref.invalidate(browsingProvider('movie'));
        ref.invalidate(catalogSummaryProvider(item.id));
      }
    } catch (_) {
      /* Reading remains usable if local history cannot be saved. */
    }
  }

  @override
  void dispose() {
    subscription?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(catalogDetailProvider(widget.id));
    final item = detail.asData?.value;
    if (item == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.id.startsWith('javbus:actress:') ? '人物资料' : '影片详情',
          ),
        ),
        body: Center(
          child: detail.isLoading
              ? const CircularProgressIndicator()
              : StatusView(
                  message: detail.error is CatalogFailure
                      ? (detail.error as CatalogFailure).message
                      : detail.hasError
                      ? '详情加载失败，请重试'
                      : '内容已不可用',
                  action: detail.hasError ? '重试' : null,
                  onAction: () =>
                      ref.invalidate(catalogDetailProvider(widget.id)),
                ),
        ),
      );
    }
    final info = item.movieInfo;
    final actress = item.actressInfo;
    final fields = info?.fields ?? actress?.fields ?? <String, String>{};
    final summary = SliverToBoxAdapter(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: item.coverUrl != null && item.pageUrl != null
                      ? CatalogImage(
                          url: item.coverUrl!,
                          referer: item.pageUrl!,
                          aspectRatio: 1.8,
                          fit: BoxFit.contain,
                          maxDecodeWidth: item.kind == ContentKind.actress
                              ? 512
                              : 1440,
                        )
                      : const AspectRatio(
                          aspectRatio: 1.8,
                          child: Center(child: Icon(FLucideIcons.imageOff)),
                        ),
                ),
                const SizedBox(height: 24),
                if (item.kind != ContentKind.actress) ...[
                  Text(
                    item.subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.theme.colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  item.displayTitle,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (item.tags.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in item.tags)
                        if (info?.genres
                                .where((genre) => genre.name == tag)
                                .firstOrNull
                            case final CatalogGenre genre)
                          ActionChip(
                            label: Text(tag),
                            onPressed: () => openGenre(context, genre),
                            side: BorderSide.none,
                            backgroundColor: context.theme.colors.muted,
                          )
                        else
                          Chip(
                            label: Text(tag),
                            side: BorderSide.none,
                            backgroundColor: context.theme.colors.muted,
                          ),
                    ],
                  ),
                ],
                if (info != null || actress != null) ...[
                  const SizedBox(height: 16),
                  for (final field in fields.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: switch (info?.vendors[field.key]) {
                        final CatalogVendor vendor => Semantics(
                          link: true,
                          child: InkWell(
                            onTap: () => openVendor(context, vendor, field.key),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(text: '${field.key}：'),
                                      TextSpan(
                                        text: vendor.name,
                                        style: TextStyle(
                                          color: context.theme.colors.primary,
                                          decoration: TextDecoration.underline,
                                        ),
                                      ),
                                    ],
                                  ),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    height: 1.7,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        _ => Text(
                          '${field.key}：${field.value}',
                          style: const TextStyle(fontSize: 15, height: 1.7),
                        ),
                      },
                    ),
                  if (info != null && info.actresses.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    for (final actor in info.actresses)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(FLucideIcons.userRound),
                        title: Text(actor.displayTitle),
                        trailing: FavoriteButton(id: actor.id, item: actor),
                        onTap: () => openItem(context, actor),
                      ),
                  ] else if (info != null && info.performers.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      '出演：${info.performers.join('、')}',
                      style: const TextStyle(fontSize: 15, height: 1.7),
                    ),
                  ],
                ] else ...[
                  const SizedBox(height: 16),
                  Text(
                    item.body,
                    style: const TextStyle(fontSize: 15, height: 1.9),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    final tail = SliverToBoxAdapter(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Divider(color: context.theme.colors.border),
                const SizedBox(height: 16),
                Text(
                  item.kind == ContentKind.movie ? '资源' : '相关影片',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(item.kind == ContentKind.movie ? '影片详情' : '人物资料'),
        actions: [
          FavoriteButton(id: item.id, item: item),
          const SizedBox(width: 8),
        ],
      ),
      body: item.kind == ContentKind.actress
          ? ContentFeed(
              key: ValueKey('actress-works:${item.id}'),
              query: FeedQuery(ContentKind.movie, filter: item.id),
              headerSlivers: [summary, tail],
              initialPage: actress?.firstWorks,
              initialError: actress?.worksError,
              emptyMessage: '暂时没有可见作品',
            )
          : CustomScrollView(
              key: PageStorageKey('detail:${item.id}'),
              slivers: [
                summary,
                if (info != null && info.images.isNotEmpty) ...[
                  const SliverToBoxAdapter(
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          '预览图',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SliverLayoutBuilder(
                    builder: (context, constraints) {
                      final padding = math.max(
                        20.0,
                        (constraints.crossAxisExtent - 680) / 2,
                      );
                      return SliverPadding(
                        padding: EdgeInsets.symmetric(horizontal: padding),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                childAspectRatio: 1.5,
                              ),
                          itemCount: info.images.length,
                          itemBuilder: (context, index) => Semantics(
                            button: true,
                            label: '查看预览图 ${index + 1}',
                            child: InkWell(
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => MovieGallery(
                                    item: item,
                                    initialIndex: index,
                                  ),
                                ),
                              ),
                              child: CatalogImage(
                                url: info.images[index].fullSize,
                                referer: item.pageUrl!,
                                aspectRatio: 1.5,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
                MovieResourcesSliver(
                  key: ValueKey('resources:${item.id}'),
                  movie: item,
                ),
              ],
            ),
    );
  }
}

class MovieGallery extends StatefulWidget {
  const MovieGallery({
    super.key,
    required this.item,
    required this.initialIndex,
  });
  final CatalogItem item;
  final int initialIndex;
  @override
  State<MovieGallery> createState() => _MovieGalleryState();
}

class _MovieGalleryState extends State<MovieGallery> {
  late int index = widget.initialIndex;
  late final pages = PageController(initialPage: index);
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.item.movieInfo!.images;
    return Scaffold(
      backgroundColor: const Color(0xff111113),
      appBar: AppBar(
        backgroundColor: const Color(0xff111113),
        foregroundColor: Colors.white,
        title: Text('${index + 1} / ${images.length}'),
      ),
      body: PageView.builder(
        controller: pages,
        itemCount: images.length,
        onPageChanged: (value) => setState(() => index = value),
        itemBuilder: (_, page) => _ZoomMovieImage(
          url: images[page].fullSize,
          referer: widget.item.pageUrl!,
        ),
      ),
    );
  }
}

class _ZoomMovieImage extends StatefulWidget {
  const _ZoomMovieImage({required this.url, required this.referer});
  final String url, referer;
  @override
  State<_ZoomMovieImage> createState() => _ZoomMovieImageState();
}

class _ZoomMovieImageState extends State<_ZoomMovieImage> {
  final transform = TransformationController();
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: transform,
    builder: (_, _) => InteractiveViewer(
      transformationController: transform,
      panEnabled: transform.value.getMaxScaleOnAxis() > 1.01,
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: CatalogImage(
          url: widget.url,
          referer: widget.referer,
          aspectRatio: null,
          fit: BoxFit.contain,
          maxDecodeWidth: 1920,
          maxDecodeHeight: null,
          backgroundColor: const Color(0xff111113),
        ),
      ),
    ),
  );
}
