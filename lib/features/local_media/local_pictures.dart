part of 'local_media_page.dart';

extension _Pictures on _LocalMediaPageState {
  Widget _pictures(String? account) {
    final photos = repository.images;
    final albums = repository.groupsFor(account, pictures: true);
    final current = albums.where((g) => g.id == widget.groupId).firstOrNull;
    if (widget.groupId != null &&
        (current == null || widget.groupOwner != account)) {
      return const PageFrame(
        title: '图片组',
        child: Center(child: Text('图片组已不可用')),
      );
    }
    final hasDirectories = repository.directories.isNotEmpty;
    final grouped = {
      if (current == null)
        for (final group in albums) ...group.files,
    };
    final visible = albums.isEmpty
        ? photos
        : photos
              .where(
                (f) => current?.files.contains(f.id) ?? !grouped.contains(f.id),
              )
              .toList();
    late final byId = {for (final f in photos) f.id: f};
    List<_FilmEntry> entries() => [
      for (final f in photos)
        _FilmEntry(
          [f],
          MovieCardContent(title: f.name),
          _LocalVideoPoster(video: f),
        ),
    ];
    Widget album(BuildContext context, int index) {
      final group = albums[index];
      void manage() => _filmGroupMenu(group, entries());
      void open() => Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => LocalMediaPage(
            pictures: true,
            groupId: group.id,
            groupOwner: account,
          ),
        ),
      );
      return InkWell(
        onTap: open,
        onLongPress: manage,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: _FilmGroupCover([
                  for (final id in group.files.take(4))
                    _LocalVideoPoster(video: byId[id]!),
                ]),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '图片组 · ${group.files.length} 张',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.theme.colors.mutedForeground,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '管理图片组',
                  onPressed: busy ? null : manage,
                  icon: const Icon(FLucideIcons.ellipsis, size: 18),
                ),
              ],
            ),
          ],
        ),
      );
    }

    Widget picture(BuildContext context, int index) {
      final f = visible[index];
      return Semantics(
        label: f.name,
        button: true,
        child: InkWell(
          onTap: () async {
            if (!f.available) {
              if (await confirm(
                    context,
                    '移除失效记录？',
                    '仅移除此图片的本地索引，原文件保留。',
                    action: '移除',
                  ) &&
                  mounted &&
                  owner == account) {
                await _run(() => repository.removeMissing({f.id}));
              }
              return;
            }
            await Navigator.of(context, rootNavigator: true).push(
              ImagePreviewRoute(
                builder: (_) => ZoomGallery(
                  initialIndex: index,
                  count: visible.length,
                  builder: (_, i) =>
                      _LocalPicturePreview(file: visible[i], owner: account),
                ),
              ),
            );
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: _LocalVideoPoster(video: f),
          ),
        ),
      );
    }

    final colors = context.theme.colors;
    final body = PullRefresh(
      onRefresh: busy ? () async {} : _scan,
      child: CustomScrollView(
        primary: widget.nested ? true : null,
        key: PageStorageKey(('local-images', account, widget.groupId)),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (busy) const ListProgress.linear(),
                  if (photos.isNotEmpty)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            current == null
                                ? '图片 · ${photos.length} 张'
                                : '${visible.length} 张',
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ),
                        if (current == null)
                          TextButton.icon(
                            onPressed: busy
                                ? null
                                : () => _editFilmGroup(entries()),
                            icon: const Icon(FLucideIcons.folderPlus, size: 18),
                            label: const Text('新建组'),
                          ),
                      ],
                    ),
                  _feedback(),
                ],
              ),
            ),
          ),
          if (current == null && albums.isNotEmpty) ...[
            SliverLayoutBuilder(
              builder: (context, c) {
                final columns = (c.crossAxisExtent / 185).floor().clamp(2, 6);
                final width =
                    (c.crossAxisExtent - 32 - 12 * (columns - 1)) / columns;
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  sliver: SliverGrid.builder(
                    itemCount: albums.length,
                    itemBuilder: album,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      mainAxisExtent:
                          width * .8 +
                          MediaQuery.textScalerOf(context).scale(55),
                    ),
                  ),
                );
              },
            ),
            if (visible.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Text(
                    '未分组 · ${visible.length} 张',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
          ],
          if (!busy &&
              photos.isEmpty &&
              repository.issues.isEmpty &&
              message == null)
            SliverToBoxAdapter(
              child: StatusView(
                message: hasDirectories ? '尚未收录图片' : '尚未添加本地目录',
                action: hasDirectories ? '重新扫描' : '目录管理',
                onAction: hasDirectories
                    ? _scan
                    : () => context.push('/me/local-media'),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 152,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
              ),
              itemCount: visible.length,
              itemBuilder: picture,
            ),
          ),
        ],
      ),
    );
    return current == null
        ? body
        : PageFrame(
            title: current.name,
            actions: [
              IconButton(
                tooltip: '管理图片组',
                onPressed: busy
                    ? null
                    : () => _filmGroupMenu(current, entries()),
                icon: const Icon(FLucideIcons.ellipsis),
              ),
            ],
            child: body,
          );
  }
}

// Each platform read returns a fresh byte array. Its MemoryImage key can
// never hit on the next opening, so keep it only while the page is in use.
final _picturePreviewProvider = FutureProvider.autoDispose
    .family<MemoryImage?, (LocalVideo, String?)>((ref, key) async {
      final (file, owner) = key;
      if (!file.available || ref.watch(localMediaOwnerProvider) != owner) {
        return null;
      }
      final bytes = await ref.watch(localMediaPlatformProvider).picture(file);
      if (!ref.mounted || bytes == null) return null;
      final image = MemoryImage(bytes);
      ref.onDispose(() => unawaited(image.evict()));
      return image;
    }, retry: (_, _) => null);

class _LocalPicturePreview extends ConsumerWidget {
  const _LocalPicturePreview({required this.file, required this.owner});
  final LocalVideo file;
  final String? owner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(localMediaOwnerProvider) != owner) {
      return const SizedBox.shrink();
    }
    final source = _picturePreviewProvider((file, owner));
    Widget failed() => TextButton(
      onPressed: () => ref.invalidate(source),
      child: const Text('图片读取失败，点击重试'),
    );
    return ref
        .watch(source)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const CircularProgressIndicator(),
          error: (_, _) => failed(),
          data: (image) => image == null
              ? failed()
              : Image(
                  image: image,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => failed(),
                ),
        );
  }
}
