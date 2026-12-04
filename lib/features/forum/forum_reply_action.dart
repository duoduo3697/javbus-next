import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// The primary thread reply action, shared by phone and split-pane readers.
class ForumReplyAction extends StatelessWidget {
  const ForumReplyAction({
    super.key,
    required this.onPressed,
    this.busy = false,
  });
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => FloatingActionButton(
    heroTag: null,
    tooltip: busy ? '正在检查回复权限' : '写回复',
    onPressed: busy ? null : onPressed,
    elevation: 0,
    highlightElevation: 0,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: SizedBox.square(
      dimension: 27,
      child: Stack(
        children: [
          const Positioned(
            left: 0,
            top: 0,
            child: Icon(FLucideIcons.messageCircle, size: 24),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: ColoredBox(
              color: context.theme.colors.primary,
              child: const Padding(
                padding: EdgeInsets.all(1),
                child: Icon(FLucideIcons.penLine, size: 13),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
