import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'profile_repository.dart';
import 'site_account.dart';

final siteProfileProvider = FutureProvider.autoDispose
    .family<SiteProfile, String>((ref, uid) {
      ref.watch(
        profileProvider.select(
          (s) => (s.asData?.value.owner, s.asData?.value.sessionValid),
        ),
      );
      return ref.watch(siteAccountProvider)!.profile(uid);
    }, retry: (_, _) => null);
