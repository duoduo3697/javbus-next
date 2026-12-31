import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/state/app_state.dart';
import '../auth/auth_repository.dart';

class ProfileState {
  const ProfileState(this.owner, this.data);
  final String owner;
  final Map<String, dynamic> data;
  bool get signedIn => owner.startsWith('javbus:user:');
  bool get isReal => signedIn;
  bool get sessionValid => signedIn && data['sessionValid'] == true;
  String get name => data['name'] as String? ?? '用户';
}

final profileProvider = AsyncNotifierProvider<ProfileController, ProfileState>(
  ProfileController.new,
);

class ProfileController extends AsyncNotifier<ProfileState> {
  @override
  // SessionGate has already verified a restored account. Expose its snapshot
  // synchronously so the first site frame can start the shared profile read.
  FutureOr<ProfileState> build() {
    final auth = ref.watch(authRepositoryProvider);
    if (auth != null) {
      ProfileState current() => auth.user == null
          ? const ProfileState('javbus:guest', {})
          : ProfileState(auth.user!.owner, {
              ...auth.user!.toJson(),
              'sessionValid': auth.verified,
              'sessionStatus': auth.status,
            });
      void changed() {
        if (ref.mounted) state = AsyncData(current());
      }

      auth.addListener(changed);
      ref.onDispose(() => auth.removeListener(changed));
      if (auth.user != null && !auth.verified) {
        unawaited(auth.verify().catchError((Object _) {}));
      }
      return current();
    }
    return const ProfileState('javbus:guest', {});
  }

  Future<String?> logout() async => ref.read(authRepositoryProvider)?.logout();
}

final localDraftsProvider = FutureProvider.autoDispose
    .family<Map<String, String>, String>(
      (ref, owner) => ref.read(localStoreProvider).listDrafts('$owner:'),
    );

/// One ordered history per provider refresh. Forum selectors share the ID
/// set, while the movie grid gets its order and labels from the same rows.
class BrowsingHistory {
  BrowsingHistory._ids(this.ids) : times = const {};
  BrowsingHistory._timed(this.times) : ids = times.keys.toList(growable: false);

  final List<String> ids;
  final Map<String, DateTime> times;
  late final Set<String> _membership = ids.toSet();

  bool contains(String id) => _membership.contains(id);
}

final browsingProvider = FutureProvider.autoDispose
    .family<BrowsingHistory, String>((ref, kind) async {
      final store = ref.watch(localStoreProvider);
      if (kind == 'movie') {
        return BrowsingHistory._timed(await store.historyTimes(kind));
      }
      return BrowsingHistory._ids(await store.history(kind));
    });
