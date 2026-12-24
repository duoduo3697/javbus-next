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
    this.historyAction,
    this.managing = false,
  });
  final CatalogItem item;
  final bool selected;
  final bool showBoard;
  final bool showPostDetails;
  final VoidCallback? onTap;
  final String? metadata;
  final Widget? trailing;
  final String? collectedAt;
  final int? readingPosition;
  final Widget? historyAction;
  final bool managing;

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
    final history = historyAction != null;
    final sourceOnly =
        item.isRemotePost &&
        (item.subtitle == '站内帖子收藏' || item.subtitle == '本地摘要不可用，点击重新加载');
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
    final titleStyle = TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      fontFamilyFallback:
          ref.watch(postTitleFontsProvider).asData?.value ??
          pendingPostTitleFonts(),
      height: 1.45,
      color: read && historyAction == null
          ? colors.mutedForeground
          : colors.foreground,
    );
    final tap = onTap ?? () => openItem(context, item);
    final avatar =
        author.isNotEmpty ||
        (showPostDetails && metadata == null && item.authorAvatarUrl != null);
    final board = showPostDetails && showBoard ? item.board?.label : null;
    final secondary = [
      if (history && board != null) board,
      if (details.isNotEmpty) details,
    ].join(' · ');
    final small = TextStyle(fontSize: 12, color: colors.mutedForeground);
    final hasRow =
        avatar ||
        secondary.isNotEmpty ||
        count != null ||
        readingPosition != null;
    return PostCard(
      onTap: tap,
      selected: selected,
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              showPostDetails ? 16 : 14,
              16,
              hasRow && showPostDetails ? 4 : 14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: history || trailing != null ? 34 : 0,
                    ),
                    child: Text(item.title, style: titleStyle),
                  ),
                ),
                if (!history && totalImages > 0) ...[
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
                  if (!history && totalImages > 3)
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
                if (!history && board != null) ...[
                  const SizedBox(height: 8),
                  Text(board, style: small.copyWith(fontSize: 11)),
                ],
                if (hasRow) ...[
                  SizedBox(height: showPostDetails ? 3 : 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: showPostDetails ? 48 : 0,
                    ),
                    child: Row(
                      children: [
                        if (!showPostDetails) ...[
                          Icon(
                            FLucideIcons.bookmark,
                            size: 14,
                            color: colors.mutedForeground,
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (avatar) const SizedBox(width: 32),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                if (author.isNotEmpty)
                                  TextSpan(
                                    text: author,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w500,
                                      color: colors.foreground,
                                    ),
                                  ),
                                if (author.isNotEmpty && secondary.isNotEmpty)
                                  const TextSpan(text: ' · '),
                                if (secondary.isNotEmpty)
                                  TextSpan(text: secondary),
                              ],
                            ),
                            style: small,
                            maxLines: history ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (readingPosition != null) ...[
                          const SizedBox(width: 8),
                          Icon(
                            FLucideIcons.bookOpen,
                            size: 14,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '读到 $readingPosition 楼',
                            style: small.copyWith(color: colors.primary),
                          ),
                        ],
                        if (!history && count != null) ...[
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
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (avatar)
            Positioned(
              left: 4,
              bottom: 4,
              width: 48,
              height: 48,
              child: Center(
                child: ForumAvatar(
                  name: author.isEmpty ? '帖子作者' : author,
                  url: item.authorAvatarUrl,
                  referer: item.pageUrl ?? '',
                  size: 24,
                  onTap: item.isRemotePost && item.authorId != null && !managing
                      ? () =>
                            context.push('/space/javbus:user:${item.authorId}')
                      : null,
                ),
              ),
            ),
          if (trailing != null)
            Positioned(top: 16, right: 16, child: trailing!),
          if (historyAction != null)
            Positioned(top: 2, right: 4, child: historyAction!),
        ],
      ),
    );
  }
}

class PostCard extends StatelessWidget {
  const PostCard({
    super.key,
    required this.onTap,
    required this.child,
    this.selected = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  });
  final VoidCallback onTap;
  final Widget child;
  final bool selected;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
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
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}
