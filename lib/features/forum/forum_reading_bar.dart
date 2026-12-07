import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

class ForumReadingBar extends StatelessWidget {
  const ForumReadingBar({
    super.key,
    required this.onReply,
    this.onFirstFloor,
    this.composing = false,
    this.returning = false,
  });

  final VoidCallback? onReply, onFirstFloor;
  final bool composing, returning;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Material(
      color: colors.background,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: composing ? '正在检查回复权限' : '写回复',
                    child: Semantics(
                      container: true,
                      button: true,
                      label: composing ? '正在检查回复权限' : '写回复',
                      enabled: onReply != null && !composing,
                      onTap: composing ? null : onReply,
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: composing ? null : onReply,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Ink(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            decoration: BoxDecoration(
                              color: colors.muted,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  FLucideIcons.penLine,
                                  size: 17,
                                  color: colors.mutedForeground,
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Text(
                                    composing ? '正在检查回复权限…' : '写回复…',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: colors.mutedForeground,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Visibility(
                  visible: onFirstFloor != null || returning,
                  maintainSize: true,
                  maintainState: true,
                  maintainAnimation: true,
                  child: SizedBox.square(
                    dimension: 48,
                    child: IconButton(
                      tooltip: returning ? '正在读取首楼' : '回到首楼',
                      onPressed: returning ? null : onFirstFloor,
                      icon: returning
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(FLucideIcons.arrowUpToLine, size: 20),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
