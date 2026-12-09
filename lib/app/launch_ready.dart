import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../shared/data/platform_actions.dart';

/// Release the native launch cover only after the destination has painted.
class LaunchReady extends StatefulWidget {
  const LaunchReady({super.key, required this.child});
  final Widget child;

  @override
  State<LaunchReady> createState() => _LaunchReadyState();
}

class _LaunchReadyState extends State<LaunchReady> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(const PlatformActions().finishLaunch());
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
