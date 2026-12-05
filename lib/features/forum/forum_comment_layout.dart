import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'forum_images.dart';

/// Shared author/content column for floors and their inline replies.
class ForumCommentLayout extends StatelessWidget {
  const ForumCommentLayout({
    super.key,
    required this.author,
    required this.avatarUrl,
    required this.referer,
    required this.children,
    this.onAuthor,
    this.onReply,
    this.onLongPress,
    this.trailing,
  });

  static const contentInset = 52.0;
  final String author, referer;
  final String? avatarUrl;
  final List<Widget> children;
  final VoidCallback? onAuthor, onReply, onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox.square(
        dimension: 48,
        child: Align(
          alignment: Alignment.topCenter,
          child: ForumAvatar(
            name: author,
            url: avatarUrl,
            referer: referer,
            size: 32,
            alignment: Alignment.topCenter,
            onTap: onAuthor,
          ),
        ),
      ),
      const SizedBox(width: 4),
      Expanded(
        child: InkWell(
          onTap: onReply,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        author,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: context.theme.colors.foreground,
                        ),
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 8),
                      trailing!,
                    ],
                  ],
                ),
                if (children.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  ...children,
                ],
              ],
            ),
          ),
        ),
      ),
    ],
  );
}
