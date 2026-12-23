part of 'local_media_page.dart';

ButtonStyle _filmGroupActionStyle(BuildContext context) =>
    FilledButton.styleFrom(
      backgroundColor: context.theme.colors.primary,
      foregroundColor: context.theme.colors.primaryForeground,
    );

class _FilmEntry {
  const _FilmEntry(this.files, this.content, this.poster, {this.group});
  final List<LocalVideo> files;
  final MovieCardContent content;
  final Widget poster;
  final LocalFilmGroup? group;
  Set<String> get ids => files.map((v) => v.id).toSet();
  String get id => group?.id ?? files.first.id;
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

class _FilmSelectionPageState extends ConsumerState<_FilmSelectionPage> {
  late final selected = {...widget.initial};
  String query = '';
  @override
  Widget build(BuildContext context) {
    final current = ref.watch(localMediaOwnerProvider) == widget.owner;
    if (!current) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.pictures ? '选择图片' : '选择影片')),
        body: const Center(child: Text('账号已切换，请返回后重新选择')),
      );
    }
    return ListenableBuilder(
      listenable: widget.repository,
      builder: (context, _) {
        final ownership = <String, LocalFilmGroup>{
          for (final group in widget.repository.groupsFor(
            widget.owner,
            pictures: widget.pictures,
          ))
            for (final id in group.files) id: group,
        };
        final validIds =
            (widget.pictures
                    ? widget.repository.images
                    : widget.repository.videos)
                .map((v) => v.id)
                .toSet();
        LocalFilmGroup? owned(_FilmEntry e) => e.ids
            .map((id) => ownership[id])
            .whereType<LocalFilmGroup>()
            .firstOrNull;
        bool disabled(_FilmEntry e) =>
            !current ||
            (owned(e) != null && owned(e)!.id != widget.group?.id) ||
            !validIds.containsAll(e.ids);
        final filtered = widget.entries
            .where(
              (e) =>
                  '${e.content.title} ${e.content.code ?? ''} ${e.files.map((f) => f.name).join(' ')}'
                      .toLowerCase()
                      .contains(query.toLowerCase()),
            )
            .toList();
        final entries = [
          ...filtered.where((e) => !disabled(e)),
          ...filtered.where(disabled),
        ];
        final chosen = widget.entries
            .where((e) => !disabled(e) && e.ids.any(selected.contains))
            .toList();
        final contents = [
          for (final e in entries)
            MovieCardContent(
              title: e.content.title,
              code: e.content.code,
              date: e.content.date,
              tags: e.content.tags,
              history: disabled(e) && owned(e) != null
                  ? '已在「${owned(e)!.name}」'
                  : e.content.history,
            ),
        ];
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
                            onChanged: (value) => setState(() => query = value),
                            decoration: InputDecoration(
                              prefixIcon: const Icon(FLucideIcons.search),
                              hintText: widget.pictures
                                  ? '搜索图片文件名'
                                  : '搜索片名或文件名',
                            ),
                          ),
                        ),
                      ),
                      if (entries.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Text(
                              widget.pictures ? '没有符合条件的图片' : '没有符合条件的影片',
                            ),
                          ),
                        )
                      else
                        SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final geometry = MovieGridMetrics(
                              context,
                              constraints.crossAxisExtent,
                              movieTablet(context)
                                  ? ref.watch(movieCardSizeProvider)
                                  : MovieCardSize.medium,
                              contents: contents,
                            );
                            return SliverPadding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                              sliver: SliverGrid(
                                gridDelegate: geometry.delegate,
                                delegate: SliverChildBuilderDelegate((
                                  context,
                                  index,
                                ) {
                                  final entry = entries[index];
                                  final checked = entry.ids.any(
                                    selected.contains,
                                  );
                                  final unavailable = disabled(entry);
                                  void toggle() => setState(() {
                                    if (checked) {
                                      selected.removeAll(entry.ids);
                                    } else {
                                      selected.addAll(entry.ids);
                                    }
                                  });
                                  return MovieCard(
                                    id: entry.id,
                                    content: contents[index],
                                    trimPosterBorder: false,
                                    poster: entry.poster,
                                    selected: checked && !unavailable,
                                    enabled: !unavailable,
                                    onTap: toggle,
                                  );
                                }, childCount: entries.length),
                              ),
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
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text('已选 ${chosen.length} 项'),
                        ),
                      ),
                      FilledButton(
                        style: _filmGroupActionStyle(context),
                        onPressed: chosen.isEmpty || !current
                            ? null
                            : () => Navigator.pop(context, <String>{
                                for (final e in chosen) ...e.ids,
                              }),
                        child: Text(widget.group == null ? '下一步' : '保存'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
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
