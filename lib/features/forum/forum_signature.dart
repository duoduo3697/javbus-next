import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

class ForumSignature extends StatelessWidget {
  const ForumSignature({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      border: Border.all(color: context.theme.colors.border),
      gradient: AppTheme.signatureGradient(context.theme),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: context.theme.colors.mutedForeground,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    ),
  );
}
