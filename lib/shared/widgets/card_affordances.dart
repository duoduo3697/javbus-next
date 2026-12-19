import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'app_menu.dart';

abstract final class CardAffordance {
  static const actionExtent = 48.0;
  static const actionIcon = 18.0;
  static const selectionSize = 22.0;
  static const selectionBorder = 1.5;
  static const posterRadius = 12.0;
  static const metadataMinHeight = 48.0;
}

/// The target remains reachable without an always-visible plate over artwork.
class CardActionButton extends StatelessWidget {
  const CardActionButton({
    super.key,
    required this.label,
    required this.onPressed,
  });
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    button: true,
    enabled: onPressed != null,
    onTap: onPressed,
    child: ExcludeSemantics(
      child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        icon: const Icon(
          FLucideIcons.ellipsis,
          size: CardAffordance.actionIcon,
        ),
        style: IconButton.styleFrom(
          foregroundColor: context.theme.colors.mutedForeground,
          backgroundColor: Colors.transparent,
          minimumSize: const Size.square(CardAffordance.actionExtent),
          maximumSize: const Size.square(CardAffordance.actionExtent),
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    ),
  );
}

/// Passive visual state: the whole card owns the accessible selection action.
class CardSelectionMark extends StatelessWidget {
  const CardSelectionMark({
    super.key,
    required this.selected,
    this.size = CardAffordance.selectionSize,
  });
  final bool selected;
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: IgnorePointer(
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected
                ? context.theme.colors.primary
                : context.theme.colors.background,
            border: selected
                ? null
                : Border.all(
                    color: context.theme.colors.mutedForeground.withValues(
                      alpha: .65,
                    ),
                    width: 1.2,
                  ),
          ),
          child: selected
              ? Icon(
                  FLucideIcons.check,
                  size: 15,
                  color: context.theme.colors.primaryForeground,
                )
              : null,
        ),
      ),
    ),
  );
}

Future<void> showHistoryCardMenu(
  BuildContext context, {
  required Future<void> Function() onRemove,
  VoidCallback? onOpen,
}) async {
  final choice = await chooseAppMenu<String>(
    context,
    label: '历史操作',
    items: [
      if (onOpen != null)
        const AppMenuItem(
          value: 'open',
          label: '查看详情',
          icon: FLucideIcons.film,
        ),
      const AppMenuItem(
        value: 'remove',
        label: '从历史移除',
        icon: FLucideIcons.trash2,
        destructive: true,
      ),
    ],
  );
  if (!context.mounted) return;
  if (choice == 'open') onOpen?.call();
  if (choice == 'remove') await onRemove();
}
