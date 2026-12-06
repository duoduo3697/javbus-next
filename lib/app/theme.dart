import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

abstract final class AppTheme {
  static final light = FThemeData(
    touch: true,
    colors: FColors.neutralLight.copyWith(
      background: const Color(0xfffaf9f7),
      foreground: const Color(0xff252328),
      primary: const Color(0xffbe3347),
      primaryForeground: Colors.white,
      muted: const Color(0xffefeeec),
      mutedForeground: const Color(0xff726d74),
      border: const Color(0xffe8e4e3),
    ),
  );
  static final dark = FThemeData(
    touch: true,
    colors: FColors.neutralDark.copyWith(
      background: const Color(0xff151416),
      foreground: const Color(0xfff3edef),
      primary: const Color(0xffff8696),
      primaryForeground: const Color(0xff341018),
      muted: const Color(0xff272428),
      mutedForeground: const Color(0xffb7afb8),
      border: const Color(0xff343036),
      card: const Color(0xff1e1b20),
    ),
  );
  static LinearGradient signatureGradient(FThemeData theme) => LinearGradient(
    colors: [
      Color.alphaBlend(
        theme.colors.primary.withValues(alpha: .08),
        theme.colors.card,
      ),
      theme.colors.card,
    ],
  );
  static Color replySurface(FThemeData theme) => Color.alphaBlend(
    theme.colors.primary.withValues(alpha: .04),
    theme.colors.card,
  );
  static ThemeData material(
    FThemeData theme,
  ) => theme.toApproximateMaterialTheme().copyWith(
    scaffoldBackgroundColor: theme.colors.background,
    appBarTheme: AppBarTheme(
      backgroundColor: theme.colors.background,
      foregroundColor: theme.colors.foreground,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dividerColor: theme.colors.border,
    dialogTheme: DialogThemeData(
      backgroundColor: theme.colors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: theme.colors.foreground,
      ),
      contentTextStyle: TextStyle(
        fontSize: 14,
        height: 1.5,
        color: theme.colors.foreground,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: theme.colors.primary,
      unselectedLabelColor: theme.colors.mutedForeground,
      indicatorColor: theme.colors.primary,
      dividerColor: Colors.transparent,
      labelStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    ),
  );
}
