import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// The approved A surface: these metrics are shared by settings, profile and
/// backup pages. Portrait stays one column regardless of available width.
abstract final class SettingsMetrics {
  static const phoneInset = 20.0;
  static double inset(BuildContext context) =>
      MediaQuery.sizeOf(context).shortestSide >= 600 ? 28 : phoneInset;
  static Color surface(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xff201d22)
      : context.theme.colors.card;
  static const tabletWidth = 620.0;
  static const detailWidth = 680.0;
  static bool wide(BuildContext context) {
    final size = MediaQuery.sizeOf(context),
        scale = MediaQuery.textScalerOf(context).scale(15) / 15;
    return size.shortestSide >= 600 &&
        size.width > size.height &&
        size.width >= 1000 * scale;
  }

  static double columnWidth(BuildContext context) =>
      wide(context) ? detailWidth : tabletWidth;
  static const sectionGap = 25.0;
  static const radius = 15.0;
}

class SettingsDetailScope extends InheritedWidget {
  const SettingsDetailScope({
    super.key,
    required this.hideHeader,
    this.onBack,
    required super.child,
  });
  final bool hideHeader;
  final VoidCallback? onBack;
  static bool hidesHeader(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SettingsDetailScope>()
          ?.hideHeader ??
      false;
  static VoidCallback? backAction(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsDetailScope>()?.onBack;
  @override
  bool updateShouldNotify(SettingsDetailScope oldWidget) =>
      hideHeader != oldWidget.hideHeader;
}

class SettingsBody extends StatelessWidget {
  const SettingsBody({
    super.key,
    required this.children,
    this.padding,
    this.maxWidth,
    this.eager = false,
  });
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final double? maxWidth;
  final bool eager;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxWidth ?? SettingsMetrics.columnWidth(context),
      ),
      child: eager
          ? SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: Padding(
                padding:
                    padding ??
                    EdgeInsets.fromLTRB(
                      SettingsMetrics.inset(context),
                      12,
                      SettingsMetrics.inset(context),
                      28,
                    ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            )
          : ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding:
                  padding ??
                  EdgeInsets.fromLTRB(
                    SettingsMetrics.inset(context),
                    12,
                    SettingsMetrics.inset(context),
                    28,
                  ),
              children: children,
            ),
    ),
  );
}

class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    this.title,
    required this.children,
    this.action,
  });
  final String? title;
  final List<Widget> children;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: SettingsMetrics.sectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(3, 0, 3, 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                  ?action,
                ],
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: SettingsMetrics.surface(context),
              borderRadius: BorderRadius.circular(SettingsMetrics.radius),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    children[i],
                    if (i < children.length - 1)
                      Divider(height: 1, thickness: 1, color: colors.border),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.icon,
    this.value,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.dense = false,
  });
  final String title;
  final IconData? icon;
  final String? value, subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;
  final bool dense;
  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Material(
      color: selected
          ? colors.primary.withValues(alpha: .1)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: dense ? 48 : 52),
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: trailing != null
                  ? 2
                  : dense
                  ? 10
                  : 12,
              horizontal: 1,
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 18,
                    color: selected ? colors.primary : colors.mutedForeground,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: dense ? 14 : 15,
                          height: 1.5,
                          color: selected ? colors.primary : colors.foreground,
                        ),
                      ),
                      if (subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            subtitle!,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.6,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (value != null) ...[
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * .32,
                    ),
                    child: Text(
                      value!,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                ],
                if (trailing != null) ...[
                  const SizedBox(width: 10),
                  trailing!,
                ] else if (onTap != null) ...[
                  const SizedBox(width: 10),
                  Icon(
                    FLucideIcons.chevronRight,
                    size: 15,
                    color: colors.mutedForeground,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsField extends StatelessWidget {
  const SettingsField(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 50),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 13),
      child: LayoutBuilder(
        builder: (context, bounds) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: math.min(118, bounds.maxWidth * .38),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.7,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: SelectableText(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(fontSize: 14, height: 1.7),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class SettingsAvatar extends StatelessWidget {
  const SettingsAvatar({super.key, required this.size, required this.name});
  final double size;
  final String name;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '$name的头像',
    image: true,
    child: SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xff272428)
              : const Color(0xfff0eeec),
        ),
        child: Icon(
          FLucideIcons.userRound,
          size: size * .46,
          color: context.theme.colors.foreground,
        ),
      ),
    ),
  );
}

/// Tablet title content follows the same column as its scrolling body. The
/// full-width hit-test box keeps a root Back target accessible in the gutter.
class SettingsToolbar extends StatelessWidget {
  const SettingsToolbar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.home = false,
  });
  final Widget title;
  final Widget? leading;
  final List<Widget> actions;
  final bool home;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = math.min(
        bounds.maxWidth,
        SettingsMetrics.columnWidth(context),
      );
      return SizedBox(
        width: bounds.maxWidth,
        height: home ? 76 : 56,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              child: SizedBox(
                width: width,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: home ? 28 : 22),
                  child: Row(
                    children: [
                      if (!home && leading != null) ...[
                        leading!,
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            fontSize: home ? 29 : 21,
                            fontWeight: FontWeight.w600,
                            letterSpacing: home ? -1 : -.4,
                          ),
                          child: title,
                        ),
                      ),
                      ...actions,
                    ],
                  ),
                ),
              ),
            ),
            if (home && leading != null)
              Positioned(
                left: math.max(8, (bounds.maxWidth - width) / 2 + 28 - 56),
                child: leading!,
              ),
          ],
        ),
      );
    },
  );
}
