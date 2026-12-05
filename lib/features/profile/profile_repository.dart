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
  Future<ProfileState> build() async {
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
final browsingProvider = FutureProvider.autoDispose
    .family<List<String>, String>(
      (ref, kind) => ref.read(localStoreProvider).history(kind),
    );
