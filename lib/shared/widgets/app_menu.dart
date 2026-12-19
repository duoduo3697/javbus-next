import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'filter_panel.dart';

class AppMenuItem<T> {
  const AppMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.trailing,
    this.selected = false,
    this.enabled = true,
    this.destructive = false,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon, trailing;
  final bool selected, enabled, destructive, dividerBefore;
}

Future<T?> chooseAppMenu<T>(
  BuildContext context, {
  required String label,
  required List<AppMenuItem<T>> items,
  BuildContext? anchor,
  Offset? position,
  bool matchAnchorWidth = false,
  String? footer,
}) => showAppMenu<T>(
  context,
  label: label,
  anchor: anchor,
  position: position,
  matchAnchorWidth: matchAnchorWidth,
  builder: (menu) => AppMenuList<T>(
    items: items,
    footer: footer,
    onSelected: (value) => Navigator.pop(menu, value),
  ),
);

/// Action menus use a bottom sheet on phones and an anchored panel on tablets.
/// Select menus always retain the trigger's width, including after rotation.
Future<T?> showAppMenu<T>(
  BuildContext context, {
  required String label,
  required WidgetBuilder builder,
  BuildContext? anchor,
  Offset? position,
  bool matchAnchorWidth = false,
}) {
  final media = MediaQuery.of(context);
  Widget surface(BuildContext menu, {bool sheet = false}) => Builder(
    builder: (surfaceContext) {
      final colors = surfaceContext.theme.colors;
      return Semantics(
        label: label,
        scopesRoute: true,
        explicitChildNodes: true,
        child: Material(
          key: const ValueKey('app-menu-surface'),
          color: colors.card,
          elevation: sheet ? 0 : 8,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sheet)
                SizedBox(
                  height: 24,
                  child: Center(
                    child: Container(
                      width: 32,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.border,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              Flexible(child: builder(menu)),
            ],
          ),
        ),
      );
    },
  );

  if (!matchAnchorWidth && media.size.width < 600) {
    return showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      constraints: BoxConstraints(maxWidth: media.size.width),
      builder: (menu) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(
                0,
                MediaQuery.sizeOf(menu).height -
                    MediaQuery.viewInsetsOf(menu).bottom -
                    MediaQuery.paddingOf(menu).vertical -
                    24,
              ),
            ),
            child: surface(menu, sheet: true),
          ),
        ),
      ),
    );
  }

  final fallback = _anchorRect(anchor);
  return showDialog<T>(
    context: context,
    useSafeArea: false,
    requestFocus: !matchAnchorWidth,
    barrierColor: matchAnchorWidth
        ? Colors.transparent
        : Colors.black.withValues(
            alpha: Theme.of(context).brightness == Brightness.dark ? .48 : .28,
          ),
    builder: (menu) => _AnchoredMenu(
      anchor: anchor,
      initial: fallback,
      point: position,
      matchWidth: matchAnchorWidth,
      child: surface(menu),
    ),
  );
}

Rect? _anchorRect(BuildContext? context) {
  if (context == null || !context.mounted) return null;
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize || !box.attached) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

class _AnchoredMenu extends StatefulWidget {
  const _AnchoredMenu({
    required this.anchor,
    required this.initial,
    required this.point,
    required this.matchWidth,
    required this.child,
  });
  final BuildContext? anchor;
  final Rect? initial;
  final Offset? point;
  final bool matchWidth;
  final Widget child;

  @override
  State<_AnchoredMenu> createState() => _AnchoredMenuState();
}

class _AnchoredMenuState extends State<_AnchoredMenu>
    with WidgetsBindingObserver {
  Rect? rect;
  bool queued = false;
  @override
  void initState() {
    super.initState();
    rect = widget.initial;
    WidgetsBinding.instance.addObserver(this);
  }

  void measure() {
    if (queued) return;
    queued = true;
    // Anchor transforms are only safe to read after the underlying route lays out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      queued = false;
      if (!mounted) return;
      final next = _anchorRect(widget.anchor);
      if (next != null && next != rect) setState(() => rect = next);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    measure();
  }

  @override
  void didChangeMetrics() => measure();
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = MediaQuery.of(context);
    return CustomSingleChildLayout(
      delegate: _MenuPosition(
        rect: rect,
        point: widget.point,
        matchWidth: widget.matchWidth,
        insets: EdgeInsets.fromLTRB(
          data.padding.left + 12,
          data.padding.top + 12,
          data.padding.right + 12,
          math.max(data.padding.bottom, data.viewInsets.bottom) + 12,
        ),
      ),
      child: widget.child,
    );
  }
}

class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition({
    required this.rect,
    required this.point,
    required this.matchWidth,
    required this.insets,
  });

  final Rect? rect;
  final Offset? point;
  final bool matchWidth;
  final EdgeInsets insets;

  Rect target(Size size) => point != null
      ? Rect.fromLTWH(point!.dx, point!.dy, 0, 0)
      : rect ??
            Rect.fromCenter(
              center: size.center(Offset.zero),
              width: 0,
              height: 0,
            );

  Rect bounds(Size size) => Rect.fromLTRB(
    insets.left,
    insets.top,
    math.max(insets.left, size.width - insets.right),
    math.max(insets.top, size.height - insets.bottom),
  );

  bool below(Rect area, Rect trigger) {
    final down = area.bottom - trigger.bottom - 8;
    final up = trigger.top - area.top - 8;
    return down >= 160 || down >= up;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final area = bounds(constraints.biggest);
    final trigger = target(constraints.biggest);
    final width = (matchWidth ? trigger.width : 360.0).clamp(0.0, area.width);
    final height = below(area, trigger)
        ? area.bottom - trigger.bottom - 8
        : trigger.top - area.top - 8;
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: height.clamp(0.0, area.height),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final area = bounds(size), trigger = target(size);
    final left = matchWidth
        ? trigger.left
        : trigger.center.dx - childSize.width / 2;
    final top = below(area, trigger)
        ? trigger.bottom + 8
        : trigger.top - childSize.height - 8;
    return Offset(
      left.clamp(area.left, math.max(area.left, area.right - childSize.width)),
      top.clamp(area.top, math.max(area.top, area.bottom - childSize.height)),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition oldDelegate) => true;
}

class AppMenuList<T> extends StatelessWidget {
  const AppMenuList({
    super.key,
    required this.items,
    required this.onSelected,
    this.footer,
    this.error,
  });

  final List<AppMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final String? footer, error;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items) ...[
            if (item.dividerBefore)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Divider(height: 1, color: colors.border),
              ),
            Semantics(
              selected: item.selected,
              button: true,
              enabled: item.enabled,
              child: Material(
                color: item.selected
                    ? Color.alphaBlend(
                        colors.primary.withValues(alpha: .07),
                        colors.card,
                      )
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: item.enabled ? () => onSelected(item.value) : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      child: IconTheme(
                        data: IconThemeData(
                          size: 20,
                          color: !item.enabled
                              ? colors.mutedForeground
                              : item.destructive
                              ? colors.destructive
                              : colors.foreground,
                        ),
                        child: Row(
                          children: [
                            if (item.icon != null) ...[
                              Icon(item.icon),
                              const SizedBox(width: 12),
                            ],
                            Expanded(
                              child: Text(
                                item.label,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.45,
                                  color: !item.enabled
                                      ? colors.mutedForeground
                                      : item.destructive
                                      ? colors.destructive
                                      : colors.foreground,
                                ),
                              ),
                            ),
                            if (item.trailing != null) ...[
                              const SizedBox(width: 8),
                              Icon(item.trailing, size: 16),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (footer != null || error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Semantics(
                liveRegion: error != null,
                child: Text(
                  error ?? footer!,
                  style: TextStyle(
                    fontSize: 12,
                    color: error == null
                        ? colors.mutedForeground
                        : colors.destructive,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

double appMenuControlWidth(BuildContext context) =>
    80 + 40 * math.max(1, MediaQuery.textScalerOf(context).scale(13) / 13);

class AppMenuSelect<T> extends StatelessWidget {
  const AppMenuSelect({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.outlined = true,
    this.filterTitle,
  });

  final String? filterTitle;
  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T>? onChanged;
  final bool outlined;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (anchor) {
      final text =
          options.where((item) => item.$1 == value).firstOrNull?.$2 ?? '$value';
      Future<void> select() async {
        final chosen = filterTitle != null
            ? await chooseFilterOption<T>(
                context,
                title: filterTitle!,
                value: value,
                options: options,
              )
            : await chooseAppMenu<T>(
                context,
                label: label,
                anchor: anchor,
                matchAnchorWidth: true,
                items: [
                  for (final (option, title) in options)
                    AppMenuItem(
                      value: option,
                      label: title,
                      selected: option == value,
                    ),
                ],
              );
        if (context.mounted && chosen != null && chosen != value) {
          onChanged?.call(chosen);
        }
      }

      final child = Row(
        children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          const SizedBox(width: 6),
          const Icon(FLucideIcons.chevronDown, size: 14),
        ],
      );
      return Tooltip(
        message: label,
        child: SizedBox(
          width: appMenuControlWidth(context),
          child: outlined
              ? FButton.raw(
                  variant: .outline,
                  onPress: onChanged == null ? null : select,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: child,
                    ),
                  ),
                )
              : Semantics(
                  button: true,
                  enabled: onChanged != null,
                  child: InkWell(
                    onTap: onChanged == null ? null : select,
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: child,
                      ),
                    ),
                  ),
                ),
        ),
      );
    },
  );
}

class AppSelectField<T> extends StatelessWidget {
  const AppSelectField({
    super.key,
    required this.value,
    required this.options,
    required this.decoration,
    required this.onChanged,
  });

  final T? value;
  final List<(T, String)> options;
  final InputDecoration decoration;
  final ValueChanged<T?>? onChanged;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (anchor) {
      final enabled = onChanged != null && options.isNotEmpty;
      final title = options
          .where((option) => option.$1 == value)
          .firstOrNull
          ?.$2;
      return Semantics(
        button: true,
        label: decoration.labelText,
        enabled: enabled,
        child: InkWell(
          onTap: !enabled
              ? null
              : () async {
                  final selected = await chooseAppMenu<T>(
                    context,
                    label: decoration.labelText ?? '选择',
                    anchor: anchor,
                    matchAnchorWidth: true,
                    items: [
                      for (final (option, text) in options)
                        AppMenuItem(
                          value: option,
                          label: text,
                          selected: option == value,
                        ),
                    ],
                  );
                  if (context.mounted &&
                      selected != null &&
                      selected != value) {
                    onChanged?.call(selected);
                  }
                },
          child: InputDecorator(
            decoration: decoration.copyWith(enabled: enabled),
            isEmpty: title == null,
            child: Row(
              children: [
                Expanded(child: Text(title ?? '')),
                const SizedBox(width: 8),
                const Icon(FLucideIcons.chevronDown, size: 16),
              ],
            ),
          ),
        ),
      );
    },
  );
}
