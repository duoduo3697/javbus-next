import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

AppBar movieWorksAppBar(
  BuildContext context, {
  required Widget title,
  required VoidCallback? onFilter,
}) => AppBar(
  leading: SizedBox.square(
    dimension: 48,
    child: BackButton(
      onPressed: () {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/');
        }
      },
    ),
  ),
  title: title,
  actions: [
    SizedBox.square(
      dimension: 48,
      child: IconButton(
        tooltip: '筛选影片',
        onPressed: onFilter,
        icon: const Icon(FLucideIcons.slidersHorizontal),
      ),
    ),
    const SizedBox(width: 8),
  ],
);
