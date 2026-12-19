import 'package:material_ui/material_ui.dart';

/// Stretching clipped posters can expose bright image edges at either boundary.
/// Keep platform physics, refresh gestures and scrollbars without that effect.
final appScrollBehavior = const MaterialScrollBehavior().copyWith(
  overscroll: false,
);
