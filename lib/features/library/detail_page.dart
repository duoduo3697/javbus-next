import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/catalog.dart';
import '../../shared/data/movie_sources.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../javdb/supplement_favorite_button.dart';
import '../javdb/supplement_state.dart';
import '../profile/profile_repository.dart';
import 'actress_detail.dart';
import 'movie_detail.dart';

class DetailPage extends ConsumerStatefulWidget {
  const DetailPage({super.key, required this.id, this.sources});
  final String id;
  final MovieSources? sources;
  @override
  ConsumerState<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends ConsumerState<DetailPage> {
  bool refreshing = false;
  Future<void> refresh() async {
    if (refreshing) return;
    refreshing = true;
    final id = widget.id;
    try {
      final repo = ref.read(catalogProvider);
      if (repo is CatalogSnapshots) {
        await (repo as CatalogSnapshots).refreshDetail(id);
      }
      if (mounted && widget.id == id) {
        ref.invalidate(catalogDetailProvider(id));
        await ref.read(catalogDetailProvider(id).future);
      }
      if (mounted && id.startsWith('javdb:movie:')) {
        ref.invalidate(supplementFavoriteProvider(id));
      }
    } catch (_) {
      if (mounted) showAppFeedback(context, '本次更新失败，请重试');
    } finally {
      refreshing = false;
    }
  }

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
          title: Semantics(
            namesRoute: true,
            label:
                widget.id.startsWith('javbus:actress:') ||
                    widget.id.startsWith('javdb:actress:')
                ? '演员资料'
                : '影片详情',
            child: const SizedBox.shrink(),
          ),
        ),
        body: ReadFailureBoundary(
          error: !detail.isLoading && detail.hasError ? detail.error : null,
          onLogin: () => context.push(
            widget.id.startsWith('javdb:') ? '/me/supplement' : '/me/login',
          ),
          child: PullRefresh(
            onRefresh: () async {
              ref.invalidate(catalogDetailProvider(widget.id));
              try {
                await ref.read(catalogDetailProvider(widget.id).future);
              } on Object {
                /* Rendered by the boundary. */
              }
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: detail.isLoading
                        ? const ListProgress()
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (item.kind == ContentKind.actress) {
      return ActressDetail(item: item, onRefresh: refresh);
    }
    return MovieDetail(
      key: ValueKey(item.id),
      item: item,
      sources:
          widget.sources?.forItem(
            item,
            supplement: ref.watch(supplementAvailableProvider),
          ) ??
          const [],
      onSource: (source) =>
          context.push('/item/${source.id}', extra: widget.sources),
    );
  }
}
