import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

InputDecoration loginDecoration(
  BuildContext context,
  String hint, {
  Widget? suffix,
}) {
  final colors = context.theme.colors;
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    hintText: hint,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    constraints: const BoxConstraints(minHeight: 56),
    border: border(colors.border),
    enabledBorder: border(colors.border),
    disabledBorder: border(colors.border),
    focusedBorder: border(colors.primary, 1.5),
    errorBorder: border(colors.destructive),
    focusedErrorBorder: border(colors.destructive, 1.5),
    suffixIcon: suffix,
    suffixIconConstraints: const BoxConstraints(minHeight: 56),
  );
}
