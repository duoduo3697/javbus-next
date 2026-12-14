import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/cache_snapshots.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../profile/profile_repository.dart';
import 'movie_detail.dart';
import 'actress_detail.dart';
import '../javdb/supplement_favorite_button.dart';

class DetailPage extends ConsumerStatefulWidget {
  const DetailPage({super.key, required this.id});
  final String id;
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
      if (mounted && widget.id == id) ref.invalidate(catalogDetailProvider(id));
      if (mounted && id.startsWith('javdb:movie:')) {
        ref.invalidate(supplementFavoriteProvider(id));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('资料刷新失败，已有内容已保留')));
      }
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
          title: Text(
            widget.id.startsWith('javbus:actress:') ? '演员资料' : '影片详情',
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
    if (item.kind == ContentKind.actress) {
      return ActressDetail(item: item, onRefresh: refresh);
    }
    return MovieDetail(key: ValueKey(item.id), item: item, onRefresh: refresh);
  }
}
