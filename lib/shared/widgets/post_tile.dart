part of 'content_widgets.dart';

class PostListSurface extends StatelessWidget {
  const PostListSurface({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ScrollToTop(
    child: ColoredBox(
      color: Color.lerp(
        context.theme.colors.background,
        context.theme.colors.muted,
        .5,
      )!,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: child,
        ),
      ),
    ),
  );
}

class PostTile extends ConsumerWidget {
  const PostTile({
    super.key,
    required this.item,
    this.selected = false,
    this.showBoard = true,
    this.showPostDetails = true,
    this.onTap,
    this.metadata,
    this.trailing,
    this.collectedAt,
    this.readingPosition,
  });
  final CatalogItem item;
  final bool selected;
  final bool showBoard;
  final bool showPostDetails;
  final VoidCallback? onTap;
  final String? metadata;
  final Widget? trailing;
  final String? collectedAt;
  final String? readingPosition;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(
      browsingProvider('post')
          .select((history) => history.value?.contains(item.id) ?? false),
    );
    final colors = context.theme.colors;
    final parts = item.subtitle.split(' · ');
    final byline = item.isRemotePost && parts.firstOrNull == item.board?.label
        ? parts.skip(1).toList()
        : parts;
    // Older favorite summaries store a source label, not an author.
    final sourceOnly = item.isRemotePost && item.subtitle == '站内帖子收藏';
    final author = showPostDetails && metadata == null && !sourceOnly
        ? byline.firstOrNull ?? ''
        : '';
    final time = byline.skip(1).join(' · ');
    final details = [
      metadata ?? (showPostDetails ? time : ''),
      if (collectedAt != null) '收藏于 $collectedAt',
    ].where((value) => value.isNotEmpty).join(' · ');
    final reply = showPostDetails
        ? item.tags
              .where((tag) => tag.startsWith('回复 ') || tag.contains('条回复'))
              .firstOrNull
        : null;
    final count = reply?.replaceFirst('回复 ', '').replaceFirst(' 条回复', '');
    final totalImages = showPostDetails ? item.images.length : 0;
    final radius = BorderRadius.circular(16);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Material(
        color: selected
            ? Color.lerp(colors.card, colors.primary, .055)
            : colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected
                ? colors.primary
                : colors.border.withValues(alpha: .65),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap ?? () => openItem(context, item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        item.title,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          // iOS simulators may lack the system emoji font.
                          fontFamilyFallback: const [
                            'PingFang SC',
                            'JNextEmoji',
                          ],
                          height: 1.45,
                          color: read
                              ? colors.mutedForeground
                              : colors.foreground,
                        ),
                      ),
                    ),
                    if (readingPosition != null) ...[
                      const SizedBox(width: 12),
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          readingPosition!,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.45,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (totalImages > 0) ...[
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final n = totalImages.clamp(1, 3);
                      final width = math.min(
                        170.0,
                        (constraints.maxWidth - 12) / 3,
                      );
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < n; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            SizedBox(
                              width: width,
                              height: width / 1.25,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: ForumImageView(
                                  image: item.images[i],
                                  referer: item.pageUrl!,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                  if (totalImages > 3)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '还有 ${totalImages - 3} 张图片',
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ),
                ],
                if (showPostDetails && showBoard && item.board != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    item.board!.label,
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
                if (author.isNotEmpty ||
                    (showPostDetails && item.authorAvatarUrl != null) ||
                    details.isNotEmpty ||
                    count != null ||
                    trailing != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (author.isNotEmpty ||
                          (showPostDetails &&
                              metadata == null &&
                              item.authorAvatarUrl != null)) ...[
                        ForumAvatar(
                          name: author.isEmpty ? '帖子作者' : author,
                          url: item.authorAvatarUrl,
                          referer: item.pageUrl ?? '',
                          size: 24,
                          onTap: item.isRemotePost && item.authorId != null
                              ? () => context.push(
                                  '/space/javbus:user:${item.authorId}',
                                )
                              : null,
                        ),
                        const SizedBox(width: 2),
                      ],
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              if (author.isNotEmpty) TextSpan(text: author),
                              if (author.isNotEmpty && details.isNotEmpty)
                                const TextSpan(text: ' · '),
                              if (details.isNotEmpty) TextSpan(text: details),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ),
                      if (count != null) ...[
                        const SizedBox(width: 12),
                        Semantics(
                          label: '回复 $count',
                          child: ExcludeSemantics(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  FLucideIcons.messageCircle,
                                  size: 15,
                                  color: colors.mutedForeground,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  count,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      ?trailing,
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
