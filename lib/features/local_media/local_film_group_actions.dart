part of 'local_media_page.dart';

extension _FilmGroupActions on _LocalMediaPageState {
  Future<String?> _groupName(String initial) => showDialog<String>(
    context: context,
    builder: (_) =>
        _FilmGroupNameDialog(initial: initial, pictures: widget.pictures),
  );

  Future<void> _editFilmGroup(
    List<_FilmEntry> entries, {
    LocalFilmGroup? group,
    Set<String> initial = const {},
  }) async {
    final account = owner;
    final selected = await Navigator.of(context, rootNavigator: true)
        .push<Set<String>>(
          MaterialPageRoute(
            builder: (_) => _FilmSelectionPage(
              entries: entries,
              pictures: widget.pictures,
              repository: repository,
              owner: account,
              group: group,
              initial: group?.files ?? initial,
            ),
          ),
        );
    if (!mounted || selected == null || owner != account) return;
    final name = group?.name ?? await _groupName('');
    if (!mounted || name == null || owner != account) return;
    final visible = {for (final entry in entries) ...entry.ids};
    final latest = repository
        .groupsFor(account, pictures: widget.pictures)
        .where((g) => g.id == group?.id)
        .firstOrNull;
    await _run(
      () => repository.saveFilmGroup(
        account,
        latest?.name ?? name,
        {...selected, if (latest != null) ...latest.files.difference(visible)},
        id: group?.id,
        pictures: widget.pictures,
      ),
    );
  }

  Future<void> _filmGroupMenu(
    LocalFilmGroup group,
    List<_FilmEntry> entries,
  ) async {
    final account = owner;
    final action = await chooseAppMenu<String>(
      context,
      label: group.name,
      items: [
        AppMenuItem(
          value: 'members',
          label: '编辑成员',
          icon: FLucideIcons.listChecks,
        ),
        AppMenuItem(value: 'rename', label: '重命名', icon: FLucideIcons.pencil),
        AppMenuItem(
          value: 'dissolve',
          label: widget.pictures ? '解散图片组' : '解散影片组',
          icon: FLucideIcons.layers,
          destructive: true,
        ),
      ],
    );
    if (!mounted || account != owner) return;
    if (action == 'members') {
      await _editFilmGroup(entries, group: group);
      return;
    }
    if (action == 'rename') {
      final name = await _groupName(group.name);
      if (!mounted || name == null || owner != account) return;
      final latest = repository
          .groupsFor(account, pictures: widget.pictures)
          .where((g) => g.id == group.id)
          .firstOrNull;
      if (latest != null) {
        await _run(
          () => repository.saveFilmGroup(
            account,
            name,
            latest.files,
            id: group.id,
            pictures: widget.pictures,
          ),
        );
      }
    }
    if (!mounted || owner != account) return;
    if (action == 'dissolve' &&
        await confirm(
          context,
          '解散「${group.name}」？',
          widget.pictures ? '图片回到未分组，原文件保留。' : '成员回到影片列表，原文件和影片资料保留。',
          action: '解散',
        )) {
      if (!mounted || owner != account) return;
      await _run(
        () => repository.dissolveFilmGroup(
          account,
          group.id,
          pictures: widget.pictures,
        ),
      );
      if (mounted &&
          widget.groupId != null &&
          owner == account &&
          !repository
              .groupsFor(account, pictures: widget.pictures)
              .any((g) => g.id == group.id)) {
        Navigator.pop(context);
      }
    }
  }

  Future<void> _entryMenu(
    _FilmEntry entry,
    List<_FilmEntry> entries,
    LocalFilmGroup? current,
  ) async {
    final account = owner;
    final extra = <AppMenuItem<String>>[
      if (entry.files.any((v) => !v.available))
        const AppMenuItem(
          value: 'removeMissing',
          label: '移除失效记录',
          icon: FLucideIcons.trash2,
          destructive: true,
        ),
      if (current == null) ...[
        const AppMenuItem(
          value: 'new',
          label: '新建影片组',
          icon: FLucideIcons.folderPlus,
        ),
        if (repository.groupsFor(account).isNotEmpty)
          const AppMenuItem(
            value: 'add',
            label: '加入影片组',
            icon: FLucideIcons.layers,
          ),
      ] else
        const AppMenuItem(
          value: 'remove',
          label: '移出影片组',
          icon: FLucideIcons.unlink,
        ),
    ];
    if (entry.files.length == 1) {
      await _fileMenu(
        entry.files.single,
        extra: extra,
        onExtra: (action) =>
            _entryAction(action, account, entry, entries, current),
      );
      return;
    }
    final action = await chooseAppMenu<String>(
      context,
      label: entry.content.title,
      items: [
        const AppMenuItem(
          value: 'files',
          label: '管理本地文件',
          icon: FLucideIcons.files,
        ),
        ...extra,
      ],
    );
    if (!mounted || owner != account || action == null) return;
    await _entryAction(action, account, entry, entries, current);
  }

  Future<void> _entryAction(
    String action,
    String? account,
    _FilmEntry entry,
    List<_FilmEntry> entries,
    LocalFilmGroup? current,
  ) async {
    if (!mounted || owner != account) return;
    if (action == 'removeMissing') {
      await _removeMissing(entry.files);
      return;
    }
    if (action == 'files') {
      await _groupMenu(entry.files);
      return;
    }
    if (action == 'new') {
      await _editFilmGroup(entries, initial: entry.ids);
      return;
    }
    if (action == 'add') {
      final target = await chooseAppMenu<String>(
        context,
        label: '加入影片组',
        items: [
          for (final group in repository.groupsFor(account))
            AppMenuItem(value: group.id, label: group.name),
        ],
      );
      if (!mounted || owner != account || target == null) return;
      final group = repository
          .groupsFor(account)
          .where((g) => g.id == target)
          .firstOrNull;
      if (group != null) {
        await _run(
          () => repository.saveFilmGroup(account, group.name, {
            ...group.files,
            ...entry.ids,
          }, id: group.id),
        );
      }
    }
    if (!mounted || owner != account) return;
    if (action == 'remove' && current != null) {
      final latest = repository
          .groupsFor(account)
          .where((g) => g.id == current.id)
          .firstOrNull;
      if (latest == null) return;
      final remaining = latest.files.difference(entry.ids);
      if (remaining.isEmpty) {
        if (!await confirm(
          context,
          '移出最后一个成员？',
          '这个影片组将解散，原文件和影片资料保留。',
          action: '移出',
        )) {
          return;
        }
        if (!mounted || owner != account) return;
        await _run(() => repository.dissolveFilmGroup(account, latest.id));
        if (mounted &&
            owner == account &&
            !repository.groupsFor(account).any((g) => g.id == latest.id)) {
          Navigator.pop(context);
        }
      } else {
        await _run(
          () => repository.saveFilmGroup(
            account,
            latest.name,
            remaining,
            id: latest.id,
          ),
        );
      }
    }
  }
}
