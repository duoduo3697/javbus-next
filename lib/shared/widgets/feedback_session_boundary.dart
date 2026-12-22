import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/auth_repository.dart';
import '../../features/javdb/supplement_session.dart';
import '../../features/javdb/supplement_state.dart';
import 'app_feedback.dart';

/// Observe established sessions without starting a profile or login request.
class FeedbackSessionBoundary extends ConsumerStatefulWidget {
  const FeedbackSessionBoundary({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<FeedbackSessionBoundary> createState() =>
      _FeedbackSessionBoundaryState();
}

class _FeedbackSessionBoundaryState
    extends ConsumerState<FeedbackSessionBoundary> {
  AuthRepository? auth;
  SupplementSession? supplement;
  Object? identity;
  Object get current => (
    auth,
    auth?.client.sessionRevision,
    auth?.verified,
    supplement,
    supplement?.revision,
    supplement?.available,
  );

  void changed() {
    if (identity != current) {
      identity = current;
      // Invalidate any in-flight operation captured in the previous session.
      dismissAppFeedback();
    }
  }

  @override
  Widget build(BuildContext context) {
    final nextAuth = ref.watch(authRepositoryProvider);
    final nextSupplement = ref.watch(supplementSessionProvider);
    if (nextAuth != auth || nextSupplement != supplement) {
      if (identity != null) dismissAppFeedback();
      auth?.removeListener(changed);
      supplement?.removeListener(changed);
      auth = nextAuth;
      supplement = nextSupplement;
      auth?.addListener(changed);
      supplement?.addListener(changed);
      identity = current;
    }
    return widget.child;
  }

  @override
  void dispose() {
    auth?.removeListener(changed);
    supplement?.removeListener(changed);
    dismissAppFeedback();
    super.dispose();
  }
}
