import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

class ContentTag extends StatelessWidget {
  const ContentTag({
    super.key,
    required this.label,
    this.onPressed,
    this.compact = false,
    this.selected,
    this.trailingIcon,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool compact;
  final bool? selected;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final text = Text(
      label,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 13,
        height: 20 / 13,
        fontWeight: FontWeight.w400,
        color: selected == true ? colors.primary : colors.foreground,
      ),
    );
    final tag = Container(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 28),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: selected == true
            ? Color.lerp(colors.background, colors.primary, .08)
            : null,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: trailingIcon == null
          ? text
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: text),
                const SizedBox(width: 6),
                Icon(trailingIcon, size: 12, color: colors.mutedForeground),
              ],
            ),
    );
    if (onPressed == null) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 0 : 10),
        child: tag,
      );
    }
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(vertical: 10),
          visualDensity: VisualDensity.standard,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        child: tag,
      ),
    );
  }
}
