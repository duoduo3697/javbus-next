import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

class ContentTag extends StatelessWidget {
  const ContentTag({super.key, required this.label, this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tag = Container(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 28),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13,
          height: 20 / 13,
          fontWeight: FontWeight.w400,
          color: colors.foreground,
        ),
      ),
    );
    if (onPressed == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: tag,
      );
    }
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(vertical: 10),
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      child: tag,
    );
  }
}
