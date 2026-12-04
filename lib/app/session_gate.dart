import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../features/auth/auth_repository.dart';

/// Keep the entire site navigation tree out of an unverified session.
class SessionGate extends StatefulWidget {
  const SessionGate({
    super.key,
    required this.auth,
    required this.site,
    required this.guest,
    required this.waiting,
  });
  final AuthRepository auth;
  final Widget Function() site, guest, waiting;

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  bool checking = false;
  String? siteOwner;
  Widget? site;

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(changed);
    checking = widget.auth.user != null && !widget.auth.verified;
    if (checking) unawaited(verify());
  }

  Future<void> verify() async {
    try {
      await widget.auth.verify();
    } catch (_) {
      // Failure leaves the app in the local catalog, without exposing account caches.
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  void changed() {
    if (!mounted) return;
    if (!widget.auth.verified || widget.auth.user?.owner != siteOwner) {
      site = null;
      siteOwner = null;
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.auth.removeListener(changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (checking) return widget.waiting();
    if (!widget.auth.verified || widget.auth.user == null) {
      return widget.guest();
    }
    siteOwner = widget.auth.user!.owner;
    return site ??= widget.site();
  }
}
