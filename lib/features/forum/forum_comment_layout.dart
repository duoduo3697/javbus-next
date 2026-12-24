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
    this.isOriginalPoster = false,
  });

  // Keep the 48 dp hit box in the gutter. Align the visible circle with copy.
  static const avatarInset = (48.0 - 32) / 2;
  static const replyIndent = 32.0;
  static const contentInset = 32.0 + 10;
  static const textGap = 4.0;
  final String author, referer;
  final String? avatarUrl;
  final List<Widget> children;
  final VoidCallback? onAuthor, onReply;
  final ValueChanged<Offset>? onLongPress;
  final Widget? trailing;
  final bool isOriginalPoster;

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
      const SizedBox(width: contentInset + avatarInset - 48),
      Expanded(
        child: GestureDetector(
          onLongPressStart: onLongPress == null
              ? null
              : (event) => onLongPress!(event.globalPosition),
          child: InkWell(
            onTap: onReply,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Flexible(
                              child: Text(
                                author,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 18 / 13,
                                  fontWeight: FontWeight.w600,
                                  color: context.theme.colors.foreground,
                                ),
                              ),
                            ),
                            if (isOriginalPoster) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Color.alphaBlend(
                                    context.theme.colors.primary.withValues(
                                      alpha: .08,
                                    ),
                                    context.theme.colors.card,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '楼主',
                                  style: TextStyle(
                                    fontSize: 11,
                                    height: 18 / 11,
                                    color: context.theme.colors.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: 8),
                        trailing!,
                      ],
                    ],
                  ),
                  if (children.isNotEmpty) ...[
                    const SizedBox(height: textGap),
                    ...children,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
