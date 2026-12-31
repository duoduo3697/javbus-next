part of 'local_media_page.dart';

ButtonStyle _filmGroupActionStyle(BuildContext context) =>
    FilledButton.styleFrom(
      backgroundColor: context.theme.colors.primary,
      foregroundColor: context.theme.colors.primaryForeground,
    );

class _FilmEntry {
  _FilmEntry(this.files, this.content, this.poster, {this.group});
  final List<LocalVideo> files;
  final MovieCardContent content;
  final Widget poster;
  final LocalFilmGroup? group;
  late final ids = files.map((v) => v.id).toSet();
  late final String id = group?.id ?? files.first.id;

  LocalFilmGroup? groupIn(Map<String, LocalFilmGroup> owners) {
    for (final file in files) {
      final owner = owners[file.id];
      if (owner != null) return owner;
    }
    return null;
  }
}

Map<String, LocalFilmGroup> _fileOwners(List<LocalFilmGroup> groups) => {
  for (final group in groups)
    for (final id in group.files) id: group,
};

List<_FilmEntry> _groupedFilms(
  List<_FilmEntry> entries,
  List<LocalFilmGroup> groups, {
  required bool pending,
}) {
  if (groups.isEmpty || entries.isEmpty) return entries;
  // The repository keeps every segment of a film in one group. Bucket in
  // visible film order, then emit groups in their original creation order.
  final owners = _fileOwners(groups);
  final buckets = <LocalFilmGroup?, List<_FilmEntry>>{};
  for (final entry in entries) {
    (buckets[entry.groupIn(owners)] ??= []).add(entry);
  }
  return [
    for (final group in groups)
      if (buckets[group] case final members?)
        _FilmEntry(
          [for (final e in members) ...e.files],
          MovieCardContent(
            hasAction: true,
            title: group.name,
            history: '影片组 · ${members.length} ${pending ? '个文件' : '部影片'}',
          ),
          _FilmGroupCover([for (final e in members.take(4)) e.poster]),
          group: group,
        ),
    ...?buckets[null],
  ];
}

/// Selection, group details and the root list all use MovieCard / MovieGridMetrics.
class _FilmSelectionPage extends ConsumerStatefulWidget {
  const _FilmSelectionPage({
    required this.entries,
    required this.pictures,
    required this.repository,
    required this.owner,
    this.group,
    this.initial = const {},
  });
  final List<_FilmEntry> entries;
  final bool pictures;
  final LocalMediaRepository repository;
  final String? owner;
  final LocalFilmGroup? group;
  final Set<String> initial;
  @override
  ConsumerState<_FilmSelectionPage> createState() => _FilmSelectionPageState();
}

// An entry can represent several files. Keep the choice on the entry even
// while search hides it, and expand it to file IDs only when saving.
class _FilmSelection extends ChangeNotifier {
  _FilmSelection(this.chosen);
  final Set<_FilmEntry> chosen;

  void toggle(_FilmEntry entry) {
    if (!chosen.remove(entry)) chosen.add(entry);
    notifyListeners();
  }
}

class _FilmSelectionPageState extends ConsumerState<_FilmSelectionPage> {
  late final selection = _FilmSelection({
    for (final entry in widget.entries)
      if (entry.ids.any(widget.initial.contains)) entry,
  });
  final query = ValueNotifier('');
  final _searchText = <_FilmEntry, String>{};

  @override
  void dispose() {
    selection.dispose();
    query.dispose();
    super.dispose();
  }

  bool _matches(_FilmEntry entry, String search) {
    final text = _searchText.putIfAbsent(entry, () {
      final content = entry.content;
      final names = entry.files.map((file) => file.name).join(' ');
      return "${content.title} ${content.code ?? ''} $names".toLowerCase();
    });
    return text.contains(search);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(localMediaOwnerProvider) != widget.owner) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.pictures ? '选择图片' : '选择影片')),
        body: const Center(child: Text('账号已切换，请返回后重新选择')),
      );
    }
    return ListenableBuilder(
      listenable: widget.repository,
      builder: (context, _) {
        final ownership = _fileOwners(
          widget.repository.groupsFor(widget.owner, pictures: widget.pictures),
        );
        final validIds =
            (widget.pictures
                    ? widget.repository.images
                    : widget.repository.videos)
                .map((v) => v.id)
                .toSet();
        final entries = <_FilmEntry>[];
        final blocked = <_FilmEntry>{};
        final contents = <_FilmEntry, MovieCardContent>{};
        for (final entry in widget.entries) {
          final owner = entry.groupIn(ownership);
          final disabled =
              (owner != null && owner.id != widget.group?.id) ||
              !validIds.containsAll(entry.ids);
          if (disabled) {
            blocked.add(entry);
          } else {
            entries.add(entry);
          }
          final content = entry.content;
          contents[entry] = MovieCardContent(
            title: content.title,
            code: content.code,
            date: content.date,
            tags: content.tags,
            history: disabled && owner != null
                ? '已在「${owner.name}」'
                : content.history,
          );
        }
        entries.addAll(blocked);
        // Only a repository update can change which choices are blocked.
        final blockedChoices = blocked.where(selection.chosen.contains).length;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              widget.group == null
                  ? (widget.pictures ? '选择图片' : '选择影片')
                  : '编辑成员',
            ),
          ),
          body: Column(
            children: [
              Expanded(
                child: MovieCardGestures(
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          child: TextField(
                            onChanged: (value) =>
                                query.value = value.toLowerCase(),
                            decoration: InputDecoration(
                              prefixIcon: const Icon(FLucideIcons.search),
                              hintText: widget.pictures
                                  ? '搜索图片文件名'
                                  : '搜索片名或文件名',
                            ),
                          ),
                        ),
                      ),
                      ValueListenableBuilder(
                        valueListenable: query,
                        builder: (context, search, _) {
                          final visible = search.isEmpty
                              ? entries
                              : entries
                                    .where((e) => _matches(e, search))
                                    .toList();
                          return _LocalFilmGrid(
                            entries: visible,
                            filtered: search.isNotEmpty,
                            emptyMessage: widget.pictures
                                ? '没有符合条件的图片'
                                : '没有符合条件的影片',
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            contentAt: (i) => contents[visible[i]]!,
                            itemBuilder: (context, i) {
                              final entry = visible[i];
                              return _card(
                                entry,
                                contents[entry]!,
                                !blocked.contains(entry),
                              );
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: ListenableBuilder(
                    listenable: selection,
                    builder: (context, _) {
                      final count = selection.chosen.length - blockedChoices;
                      return Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text('已选 $count 项'),
                            ),
                          ),
                          FilledButton(
                            style: _filmGroupActionStyle(context),
                            onPressed: count == 0
                                ? null
                                : () => Navigator.pop(context, <String>{
                                    for (final e in widget.entries)
                                      if (selection.chosen.contains(e) &&
                                          !blocked.contains(e))
                                        ...e.ids,
                                  }),
                            child: Text(widget.group == null ? '下一步' : '保存'),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _card(_FilmEntry entry, MovieCardContent content, bool enabled) {
    return StatefulBuilder(
      key: ValueKey(entry.id),
      builder: (context, update) => MovieCard(
        id: entry.id,
        content: content,
        trimPosterBorder: false,
        poster: entry.poster,
        selected: enabled && selection.chosen.contains(entry),
        enabled: enabled,
        onTap: enabled ? () => update(() => selection.toggle(entry)) : null,
      ),
    );
  }
}

class _FilmGroupCover extends StatelessWidget {
  const _FilmGroupCover(this.posters);
  final List<Widget> posters;
  @override
  Widget build(BuildContext context) {
    final images = posters.take(4).toList();
    Widget cell(int i) => Expanded(child: images[i]);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (images.length == 1)
          images.first
        else if (images.length == 2)
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [cell(0), const SizedBox(width: 2), cell(1)],
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: images.length == 3
                    ? images[0]
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [cell(0), const SizedBox(height: 2), cell(2)],
                      ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    cell(1),
                    const SizedBox(height: 2),
                    cell(images.length == 3 ? 2 : 3),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _FilmGroupNameDialog extends StatefulWidget {
  const _FilmGroupNameDialog({required this.initial, required this.pictures});
  final bool pictures;
  final String initial;
  @override
  State<_FilmGroupNameDialog> createState() => _FilmGroupNameDialogState();
}

class _FilmGroupNameDialogState extends State<_FilmGroupNameDialog> {
  late final controller = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void save() {
    if (controller.text.trim().isNotEmpty) {
      Navigator.pop(context, controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.initial.isEmpty ? (widget.pictures ? '新建图片组' : '新建影片组') : '重命名',
    ),
    content: TextField(
      controller: controller,
      autofocus: true,
      maxLength: 40,
      textInputAction: TextInputAction.done,
      decoration: const InputDecoration(labelText: '组名'),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        style: _filmGroupActionStyle(context),
        onPressed: controller.text.trim().isEmpty ? null : save,
        child: const Text('保存'),
      ),
    ],
  );
}
