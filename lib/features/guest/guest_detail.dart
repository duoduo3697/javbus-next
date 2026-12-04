part of 'guest_app.dart';

class _GuestDetail extends StatefulWidget {
  const _GuestDetail(this.library, this.id);
  final GuestLibrary library;
  final String id;
  @override
  State<_GuestDetail> createState() => _GuestDetailState();
}

class _GuestDetailState extends State<_GuestDetail> {
  bool busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          widget.library.visit(widget.id).catchError((Object _) {
            if (mounted) inform(context, '浏览记录未保存');
          }),
        );
      }
    });
  }

  Future<void> change(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) inform(context, '保存失败，原有记录仍保留，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> editNote() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _NoteEditor(widget.library, widget.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _libraryBody(widget.library, (catalog) {
    final f = catalog.film(widget.id);
    if (f == null) {
      return const PageFrame(
        title: '作品详情',
        child: Center(child: StatusView(message: '没有找到作品')),
      );
    }
    final entry = widget.library.entry(f.id);
    return PageFrame(
      title: '作品详情',
      actions: [
        IconButton(
          tooltip: entry.favorite ? '取消收藏' : '收藏',
          onPressed: busy
              ? null
              : () => change(() => widget.library.toggleFavorite(f.id)),
          icon: Icon(
            entry.favorite ? FLucideIcons.bookmarkCheck : FLucideIcons.bookmark,
            color: entry.favorite ? context.theme.colors.primary : null,
          ),
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 112, child: _Poster(f)),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.title,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      f.originalTitle,
                      style: TextStyle(
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${f.year} · ${f.genres.join(' / ')}',
                      style: const TextStyle(height: 1.6),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 28),
          const Text(
            '作品介绍',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          SelectableText(f.description, style: const TextStyle(height: 1.8)),
          const SizedBox(height: 24),
          if (f.directors.isNotEmpty) ...[
            const Text(
              '导演',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final id in f.directors)
                  TextButton(
                    onPressed: () => context.push('/person/$id'),
                    child: Text(catalog.people[id]!.name),
                  ),
              ],
            ),
          ],
          if (f.cast.isNotEmpty) ...[
            const Text(
              '演员',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final id in f.cast)
                  TextButton(
                    onPressed: () => context.push('/person/$id'),
                    child: Text(catalog.people[id]!.name),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              const Expanded(
                child: Text(
                  '我的评分',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              if (entry.rating != 0)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => change(() => widget.library.rate(f.id, 0)),
                  child: const Text('清除'),
                ),
            ],
          ),
          Wrap(
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  tooltip: '$i 星',
                  isSelected: entry.rating >= i,
                  onPressed: busy
                      ? null
                      : () => change(() => widget.library.rate(f.id, i)),
                  icon: Icon(
                    entry.rating >= i
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: entry.rating >= i
                        ? context.theme.colors.primary
                        : context.theme.colors.mutedForeground,
                  ),
                ),
            ],
          ),
          Text(
            entry.rating == 0 ? '还没有评分 · 仅保存在本机' : '${entry.rating} 星 · 仅保存在本机',
            style: TextStyle(
              fontSize: 12,
              color: context.theme.colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              const Expanded(
                child: Text(
                  '观影笔记',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                onPressed: editNote,
                child: Text(entry.note.isEmpty ? '写笔记' : '编辑'),
              ),
            ],
          ),
          if (entry.note.isEmpty)
            Text(
              '记录一些自己的想法',
              style: TextStyle(color: context.theme.colors.mutedForeground),
            )
          else
            SelectableText(entry.note, style: const TextStyle(height: 1.8)),
          const SizedBox(height: 28),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('资料与封面来源', style: TextStyle(fontSize: 14)),
            children: [
              SelectableText(
                '基础资料：Wikidata（CC0）\n${f.source}\n\n封面：${f.coverCredit}\n${f.coverLicense}\n尺寸调整与 WebP 压缩\n${f.coverSource}\n${f.coverLicenseUrl}',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.7,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  });
}

class _NoteEditor extends StatefulWidget {
  const _NoteEditor(this.library, this.id);
  final GuestLibrary library;
  final String id;
  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final initial = widget.library.entry(widget.id).note;
  late final note = TextEditingController(text: initial)..addListener(changed);
  bool busy = false, saved = false;
  void changed() => setState(() {});
  @override
  void dispose() {
    note.removeListener(changed);
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy && (saved || note.text == initial),
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop || busy) return;
      if (await confirm(context, '放弃本次修改？', '已保存的笔记仍然保留。') && context.mounted) {
        setState(() => saved = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).pop();
        });
      }
    },
    child: PageFrame(
      title: '观影笔记',
      actions: [
        TextButton(
          onPressed: busy
              ? null
              : () async {
                  setState(() => busy = true);
                  try {
                    await widget.library.saveNote(widget.id, note.text);
                    if (mounted) {
                      setState(() {
                        saved = true;
                        busy = false;
                      });
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) Navigator.of(context).pop();
                      });
                    }
                  } catch (_) {
                    if (context.mounted) {
                      setState(() => busy = false);
                      inform(context, '笔记未保存，编辑内容仍在本页');
                    }
                  }
                },
          child: Text(busy ? '保存中…' : '保存'),
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            widget.library.catalog!.film(widget.id)!.title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: note,
            autofocus: true,
            enabled: !busy,
            minLines: 8,
            maxLines: null,
            decoration: const InputDecoration(
              labelText: '写下你的观影感受',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '仅保存在本机，不会发布到网站',
            style: TextStyle(
              fontSize: 12,
              color: context.theme.colors.mutedForeground,
            ),
          ),
          if (initial.isNotEmpty)
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (await confirm(
                        context,
                        '清空笔记编辑内容？',
                        '点击保存后才更新本机笔记，收藏和评分会保留。',
                      )) {
                        note.clear();
                      }
                    },
              child: const Text('清空笔记内容'),
            ),
        ],
      ),
    ),
  );
}
