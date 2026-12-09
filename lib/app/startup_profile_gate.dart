import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/profile/profile_repository.dart';
import '../features/profile/site_profile_provider.dart';

/// Prepare the existing shared profile while a restored session is loading.
class StartupProfileGate extends ConsumerStatefulWidget {
  const StartupProfileGate({
    super.key,
    required this.waiting,
    required this.child,
  });
  final Widget waiting, child;

  @override
  ConsumerState<StartupProfileGate> createState() => _StartupProfileGateState();
}

class _StartupProfileGateState extends ConsumerState<StartupProfileGate> {
  bool ready = false;

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(profileProvider);
    final person = account.asData?.value;
    // Keep this same provider alive until logout, even if "My" opens later.
    final profile = person?.sessionValid == true
        ? ref.watch(siteProfileProvider(person!.owner.substring(12)))
        : null;
    if (!ready) {
      if (account.isLoading || profile?.isLoading == true) {
        return widget.waiting;
      }
      // A profile failure must not turn a verified login into a failed login.
      ready = true;
    }
    return widget.child;
  }
}
