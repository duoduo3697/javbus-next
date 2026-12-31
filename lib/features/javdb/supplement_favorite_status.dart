import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/state/app_state.dart';
import 'supplement_catalog.dart';
import 'supplement_state.dart';

final supplementFavoriteProvider = FutureProvider.autoDispose
    .family<({bool selected, bool editable}), String>((ref, id) async {
      ref.watch(supplementStatusProvider);
      final session = ref.watch(supplementSessionProvider);
      final repo = ref.watch(catalogProvider);
      if (session?.available != true || repo is! SupplementCatalog) {
        return (selected: false, editable: false);
      }
      if (id.startsWith('javdb:actress:')) {
        final selected = await repo.actorSelected(
          id,
          isCurrent: () => ref.mounted,
        );
        return (selected: selected, editable: true);
      }
      final review = await repo.review(id);
      return (
        selected: review?['status'] == 'want_watch',
        editable: review == null || review['status'] == 'want_watch',
      );
    }, retry: (_, _) => null);
