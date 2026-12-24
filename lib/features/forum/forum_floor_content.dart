part of 'remote_post_reader.dart';

extension _FloorContent on RemotePostReaderState {
  Widget _block(
    ForumBlock block,
    ForumReply floor, {
    bool signature = false,
    ForumComment? comment,
    bool interactive = true,
    bool contentAnchors = true,
  }) {
    if (block.table case final table?) {
      final anchored =
          contentAnchors &&
          table.indexItems != null &&
          block.sourceSpan == block.leaves.length;
      return ForumMediaTable(
        table: table,
        builder: (child) {
          final body = _block(
            child,
            floor,
            signature: signature,
            comment: comment,
            interactive: interactive,
            contentAnchors: anchored,
          );
          return !signature &&
                  comment == null &&
                  anchored &&
                  child.sourceIndex != null
              ? KeyedSubtree(
                  key: keys.putIfAbsent(
                    '${floor.id}:${child.sourceIndex}',
                    GlobalKey.new,
                  ),
                  child: body,
                )
              : body;
        },
      );
    }
    final image = block.image;
    Widget body = image != null
        ? signature
              ? ForumImageView(
                  image: image,
                  referer: floor.pageUri!.toString(),
                  signature: true,
                  onOpen: () => _gallery(image, floor),
                )
              : Semantics(
                  button: true,
                  label: '查看帖子图片',
                  child: GestureDetector(
                    onLongPressStart: (_) =>
                        _gallery(image, floor, showMenu: true),
                    child: InkWell(
                      onTap: () =>
                          block.imageLink != null &&
                              block.imageLink.toString() != image.url
                          ? _link(block.imageLink.toString())
                          : _gallery(image, floor),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        child: ForumImageView(
                          image: image,
                          referer: floor.pageUri!.toString(),
                          initialSize: imageSizes[image.url],
                          onSize: (size) => _rememberImageSize(image.url, size),
                        ),
                      ),
                    ),
                  ),
                )
        : _ForumText(
            spans: block.spans,
            onLink: _link,
            onMovieCode: signature ? null : _movieCode,
            compact: signature,
            quoted: block.quoted,
            article: floor.floor == 1 && comment == null,
            onTap:
                !interactive ||
                    signature ||
                    (floor.floor == 1 && comment == null)
                ? null
                : () => _compose(
                    ForumWriteKind.comment,
                    floor: floor,
                    comment: comment,
                  ),
            onLongPress: signature
                ? null
                : (position) => _floorMenu(
                    floor,
                    comment: comment,
                    selectionAt: position,
                  ),
          );
    return body;
  }

  Widget _quote(_Entry row, {ForumComment? comment}) => GestureDetector(
    excludeFromSemantics: true,
    // Consume reference taps so the enclosing reply target stays inactive here.
    onTap: () {},
    onLongPressStart: (event) =>
        _floorMenu(row.floor, comment: comment, menuAt: event.globalPosition),
    child: Container(
      key: comment == null
          ? ValueKey('quote-${row.floor.id}-${row.block}')
          : null,
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.replySurface(context.theme),
        border: Border(
          left: BorderSide(color: context.theme.colors.primary, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < row.quote.length; i++)
            Padding(
              key: comment == null
                  ? keys.putIfAbsent(
                      _Entry(
                        row.floor,
                        row.quote[i].sourceIndex ?? row.block + i,
                        row.quote[i],
                      ).key,
                      GlobalKey.new,
                    )
                  : null,
              padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
              child: _block(
                row.quote[i],
                row.floor,
                comment: comment,
                interactive: false,
              ),
            ),
        ],
      ),
    ),
  );

  bool _isOriginalPoster(String? userId) {
    final authorId =
        reader.authorId ?? allReader?.authorId ?? initialSummary?.authorId;
    return userId != null && authorId != null && userId == authorId;
  }

  Widget _comments(ForumReply floor) {
    final state = reader.comments[floor.id]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final comment in state.items.take(state.visible))
          Padding(
            key: ValueKey('comment-${comment.id}'),
            padding: const EdgeInsets.only(bottom: 8),
            child: ForumCommentLayout(
              author: comment.author,
              isOriginalPoster: _isOriginalPoster(comment.authorId),
              avatarUrl: comment.avatarUrl,
              referer: floor.pageUri!.toString(),
              onAuthor: comment.authorId == null
                  ? null
                  : () =>
                        context.push('/space/javbus:user:${comment.authorId}'),
              onReply: () => _compose(
                ForumWriteKind.comment,
                floor: floor,
                comment: comment,
              ),
              onLongPress: (point) =>
                  _floorMenu(floor, comment: comment, menuAt: point),
              children: [
                if (comment.replyTo != null)
                  Text(
                    '回复 ${comment.replyTo}',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.theme.colors.mutedForeground,
                    ),
                  ),
                for (final entry in _contentEntries(floor, comment.content))
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: ForumCommentLayout.textGap,
                    ),
                    child: entry.quote.isNotEmpty
                        ? _quote(entry, comment: comment)
                        : _block(
                            entry.content!,
                            floor,
                            comment: comment,
                            interactive: false,
                          ),
                  ),
                if (comment.content.isEmpty)
                  Text(
                    comment.body,
                    style: const TextStyle(fontSize: 15, height: 1.5),
                  ),
                if (comment.time != null) ...[
                  if (comment.content.isEmpty)
                    const SizedBox(height: ForumCommentLayout.textGap),
                  _timeLabel(comment.time!),
                ],
              ],
            ),
          ),
        if (state.error != null)
          Text(
            state.error is CatalogFailure
                ? (state.error as CatalogFailure).message
                : '回复读取失败，已有内容已保留',
            style: const TextStyle(fontSize: 12),
          ),
        if (state.hasMore)
          TextButton(
            key: ValueKey('more-comments-${floor.id}'),
            onPressed: state.loading
                ? null
                : () => reader.moreComments(floor.id),
            child: Text(
              state.loading
                  ? '正在加载回复…'
                  : state.error != null
                  ? '回复加载失败，点击重试'
                  : state.total == null
                  ? '查看更多回复'
                  : '查看更多回复 · 剩余 ${math.max(0, state.total! - state.visible)} 条',
            ),
          ),
      ],
    );
  }

  Widget _floorHeader(_Entry row, String? views) {
    final floor = row.floor;
    final first = row.content == null
        ? null
        : _Entry(floor, 0, row.content, quote: row.quote);
    final colors = context.theme.colors;
    final inlineTime = _timeInHeader(floor);
    return Column(
      children: [
        if (floor.floor != 1)
          Padding(
            padding: const EdgeInsets.only(
              left: ForumCommentLayout.avatarInset,
            ),
            child: Divider(height: 28, color: colors.border),
          ),
        ForumCommentLayout(
          author: floor.author,
          isOriginalPoster:
              floor.floor == 1 || _isOriginalPoster(floor.authorId),
          avatarUrl: floor.avatarUrl,
          referer: floor.pageUri!.toString(),
          onAuthor: floor.authorId == null
              ? null
              : () => context.push('/space/javbus:user:${floor.authorId}'),
          onReply: floor.floor == 1
              ? null
              : () => _compose(ForumWriteKind.comment, floor: floor),
          onLongPress: (point) => _floorMenu(floor, menuAt: point),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (floor.floor != null) ...[
                Text(
                  '#${floor.floor}',
                  style: TextStyle(fontSize: 11, color: colors.mutedForeground),
                ),
              ],
            ],
          ),
          children: [
            if (floor.floor == 1 && (floor.time != null || views != null))
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  if (floor.time != null) _timeLabel(floor.time!),
                  if (views != null)
                    Text(
                      '${floor.time == null ? "" : "·  "}$views 次浏览',
                      style: TextStyle(
                        fontSize: 11,
                        height: 14 / 11,
                        color: colors.mutedForeground,
                      ),
                    ),
                ],
              ),
            if (first != null)
              Padding(
                key: keys.putIfAbsent(first.key, GlobalKey.new),
                padding: EdgeInsets.zero,
                child: first.quote.isNotEmpty
                    ? _quote(first)
                    : _block(first.content!, floor, interactive: false),
              ),
            if (inlineTime) ...[
              const SizedBox(height: ForumCommentLayout.textGap),
              KeyedSubtree(
                // Keep saved timestamp anchors valid after joining this row.
                key: keys.putIfAbsent('${floor.id}:-4', GlobalKey.new),
                child: _timeLabel(floor.time!),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
