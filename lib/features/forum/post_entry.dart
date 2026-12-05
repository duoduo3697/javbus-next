import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';
import 'forum_editor.dart';

class PostEntry extends ConsumerWidget {
  const PostEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    heightFactor: 1,
    child: Semantics(
      button: true,
      label: '发帖',
      child: Tooltip(
        message: '发帖',
        excludeFromSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => choosePostBoard(context, ref),
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: context.theme.colors.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  FLucideIcons.plus,
                  size: 22,
                  color: context.theme.colors.primaryForeground,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> choosePostBoard(BuildContext context, WidgetRef ref) async {
  final board = await showModalBottomSheet<ForumBoard>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('发帖到'),
              trailing: IconButton(
                tooltip: '关闭板块选择',
                onPressed: () => Navigator.pop(sheet),
                icon: const Icon(FLucideIcons.x),
              ),
            ),
            for (final board in ForumBoard.values)
              ListTile(
                title: Text(board.label),
                trailing: const Icon(FLucideIcons.chevronRight, size: 20),
                onTap: () => Navigator.pop(sheet, board),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (context.mounted && board != null) {
    await checkPostAccess(context, ref, board);
  }
}
