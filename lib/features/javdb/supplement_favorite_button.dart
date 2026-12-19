import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/favorite_icon.dart';
import 'supplement_catalog.dart';
import 'supplement_state.dart';
import 'supplement_favorites.dart';
import 'javdb_models.dart';

final supplementFavoriteProvider = FutureProvider.autoDispose
    .family<({bool selected, bool editable}), String>((ref, id) async {
      ref.watch(supplementStatusProvider);
      final session = ref.watch(supplementSessionProvider);
      final repo = ref.watch(catalogProvider);
      if (session?.available != true || repo is! SupplementCatalog) {
        return (selected: false, editable: false);
      }
      if (id.startsWith('javdb:actress:')) {
        ref.watch(supplementActorsProvider);
        return (selected: await repo.actorSelected(id), editable: true);
      }
      final review = await repo.review(id);
      return (
        selected: review?['status'] == 'want_watch',
        editable: review == null || review['status'] == 'want_watch',
      );
    }, retry: (_, _) => null);

class SupplementFavoriteButton extends ConsumerStatefulWidget {
  const SupplementFavoriteButton({
    super.key,
    required this.item,
    this.iconSize = 24,
    this.controller,
  });
  final CatalogItem item;
  final double iconSize;
  final FavoriteButtonController? controller;
  @override
  ConsumerState<SupplementFavoriteButton> createState() =>
      _SupplementFavoriteButtonState();
}

class _SupplementFavoriteButtonState
    extends ConsumerState<SupplementFavoriteButton> {
  final localController = FavoriteButtonController();
  @override
  void dispose() {
    localController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(supplementAvailableProvider)) return const SizedBox.shrink();
    final actor = widget.item.kind == ContentKind.actress;
    final id = actor ? javdbActorCollectionId(widget.item.id) : widget.item.id;
    final value = ref.watch(supplementFavoriteProvider(id));
    final selected = value.asData?.value.selected == true;
    final action = widget.controller ?? localController;
    return ListenableBuilder(
      listenable: action,
      builder: (context, _) {
        final busy = action.busy;
        return IconButton(
          tooltip: busy
              ? '正在保存收藏'
              : value.isLoading
              ? '正在读取收藏'
              : value.hasError
              ? '重新检查收藏'
              : value.asData?.value.editable == false
              ? '已记录观看状态'
              : selected
              ? '取消收藏'
              : '收藏',
          onPressed:
              busy || value.isLoading || value.asData?.value.editable == false
              ? null
              : () async {
                  action.setBusy(true);
                  try {
                    if (value.hasError) {
                      ref.invalidate(supplementFavoriteProvider(id));
                      return;
                    }
                    final repo = ref.read(catalogProvider);
                    if (repo is! SupplementCatalog) return;
                    if (actor) {
                      await ref
                          .read(supplementActorsProvider.notifier)
                          .setActor(widget.item, !selected);
                    } else {
                      await repo.setWanted(widget.item, !selected);
                      if (mounted) ref.invalidate(supplementSavedProvider);
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            e is CatalogFailure
                                ? e.message
                                : '收藏状态尚未确认，请刷新详情核对',
                          ),
                        ),
                      );
                    }
                  } finally {
                    if (mounted) ref.invalidate(supplementFavoriteProvider(id));
                    action.setBusy(false);
                  }
                },
          icon: FavoriteIcon(
            selected: selected,
            busy: busy || value.isLoading,
            size: widget.iconSize,
          ),
        );
      },
    );
  }
}
