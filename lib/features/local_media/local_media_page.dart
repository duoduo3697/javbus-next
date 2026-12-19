import '../javdb/supplement_state.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/catalog_source.dart';
import '../search/movie_search_controller.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/cached_bytes_image.dart';
import '../../shared/widgets/image_retention.dart';
import '../../shared/widgets/movie_cards.dart';
import '../../shared/widgets/content_widgets.dart';
import '../profile/profile_widgets.dart';
import 'local_media_repository.dart';
import 'local_media_matcher.dart';
import 'shizuku_directory_page.dart';

import 'package:go_router/go_router.dart';

import 'local_player_page.dart';
import 'local_resume_banner.dart';

part 'local_film_group_pages.dart';

class LocalMediaPage extends ConsumerStatefulWidget {
  const LocalMediaPage({
    super.key,
    this.management = false,
    this.pendingOnly = false,
    this.nested = false,
    this.onShowPending,
    this.source,
    this.groupId,
    this.groupOwner,
  });
  final bool management, pendingOnly, nested;
  final MovieSource? source;
  final String? groupId, groupOwner;
  final VoidCallback? onShowPending;
  @override
  ConsumerState<LocalMediaPage> createState() => _LocalMediaPageState();
}

class _LocalMediaPageState extends ConsumerState<LocalMediaPage> {
  late final repository = ref.read(localMediaProvider);
  bool busy = false;
  String summaryKey = '';
  Future<List<CatalogItem>>? summaries;
  String? message;
  String? get owner => ref.read(localMediaOwnerProvider);
  @override
  void initState() {
    super.initState();
    unawaited(_run(repository.load));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => message = e is PlatformException
              ? e.message ?? '目录操作失败，请重新授权后重试'
              : '操作未完成，原有记录已保留，请重试',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          summaryKey = '';
        });
      }
    }
  }

  Future<void> _add() async {
    var enhanced = false;
    if (repository.platform.supportsShizuku) {
      final type = await chooseAppMenu<String>(
        context,
        label: '添加目录',
        items: const [
          AppMenuItem(
            value: 'system',
            label: '系统目录授权',
            icon: FLucideIcons.folder,
          ),
          AppMenuItem(
            value: 'shizuku',
            label: 'Shizuku 目录',
            icon: FLucideIcons.folderKey,
          ),
        ],
      );
      if (!mounted || type == null) return;
      enhanced = type == 'shizuku';
    }
    await _run(() async {
      final directory = enhanced
          ? await Navigator.of(context).push<MediaDirectory>(
              MaterialPageRoute(builder: (_) => const ShizukuDirectoryPage()),
            )
          : await repository.platform.pickDirectory();
      if (directory == null || !mounted) return;
      await repository.add(directory);
      await repository.scan(directory);
      await _match();
    });
  }

  Future<void> _scan() => _run(() async {
    await repository.load();
    var failures = 0;
    for (final directory in [...repository.directories]) {
      try {
        await repository.scan(directory);
      } catch (_) {
        failures++;
      }
      if (!mounted) return;
    }
    await _match();
    if (mounted) {
      setState(
        () => message = failures > 0
            ? '$failures 个目录无法完整读取，旧记录已保留。请检查目录授权；Shizuku 目录还需确认服务正在运行并已授权。'
            : message,
      );
    }
  });
  Future<void> _match() async {
    final account = owner;
    if (account == null) return;
    final session = ref.read(supplementSessionProvider);
    final revision = session?.revision;
    final available = ref.read(supplementAvailableProvider);
    try {
      await matchLocalVideos(
        media: repository,
        catalog: ref.read(catalogProvider),
        owner: account,
        includeSupplement: available,
        isCurrent: () =>
            mounted &&
            owner == account &&
            session?.revision == revision &&
            ref.read(supplementAvailableProvider) == available,
      );
    } catch (_) {
      if (mounted) setState(() => message = '扫描记录已保存，在线匹配未完成，请稍后重新扫描或手动匹配');
    }
  }

  Future<void> _scanDirectory(MediaDirectory directory) => _run(() async {
    await repository.scan(directory);
    await _match();
  });

  Widget _directoryIssues() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final directory in repository.directories)
        if (repository.issues[directory.token] case final issue?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${directory.name}：${issue.message}',
                  style: TextStyle(color: context.theme.colors.mutedForeground),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => _scanDirectory(directory),
                      child: const Text('重试此目录'),
                    ),
                    if (issue.reauthorize)
                      TextButton(
                        onPressed: busy ? null : _add,
                        child: const Text('重新选择目录'),
                      ),
                    if (issue.shizuku)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => _run(repository.platform.openShizuku),
                        child: const Text('打开 Shizuku'),
                      ),
                  ],
                ),
              ],
            ),
          ),
    ],
  );

  Widget _feedback() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _directoryIssues(),
      if (message != null &&
          (repository.issues.isEmpty || message!.startsWith('扫描记录已保存')))
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(message!)),
      if (message?.startsWith('扫描记录已保存') == true)
        TextButton(
          onPressed: busy ? null : () => _run(_match),
          child: const Text('重试资料匹配'),
        ),
    ],
  );

  Future<void> _directoryMenu(MediaDirectory directory) async {
    final action = await chooseAppMenu<String>(
      context,
      label: directory.name,
      items: const [
        AppMenuItem(value: 'scan', label: '重新扫描', icon: FLucideIcons.refreshCw),
        AppMenuItem(
          value: 'remove',
          label: '移除目录',
          icon: FLucideIcons.folderMinus,
          destructive: true,
        ),
      ],
    );
    if (!mounted) return;
    if (action == 'scan') await _scanDirectory(directory);
    if (!mounted) return;
    if (action == 'remove' &&
        await confirm(
          context,
          '移除这个目录？',
          '仅移除本地索引和授权，不会删除原视频。',
          action: '移除',
        )) {
      if (mounted) await _run(() => repository.remove(directory));
    }
  }

  Future<void> _removeMissing(List<LocalVideo> files) async {
    if (await confirm(
      context,
      '移除失效记录？',
      '仅移除已确认失效的本地记录，不会删除视频文件；仍可用的文件会保留。',
      action: '移除',
    )) {
      if (mounted) {
        await _run(
          () => repository.removeMissing(files.map((v) => v.id).toSet()),
        );
      }
    }
  }

  Future<void> _fileMenu(
    LocalVideo video, {
    List<AppMenuItem<String>> extra = const [],
    Future<void> Function(String)? onExtra,
  }) async {
    final account = owner;
    final binding = account == null ? null : video.bindings[account];
    final action = await chooseAppMenu<String>(
      context,
      label: video.name,
      items: [
        AppMenuItem(
          value: 'play',
          label: '本地播放',
          icon: FLucideIcons.play,
          enabled: video.available,
        ),
        ...extra,
        if (account != null) ...[
          if (binding != null)
            const AppMenuItem(
              value: 'detail',
              label: '影片详情',
              icon: FLucideIcons.film,
            ),
          AppMenuItem(
            value: 'bind',
            label: binding == null ? '手动匹配' : '修改关联',
            icon: FLucideIcons.search,
          ),
          if (binding != null)
            const AppMenuItem(
              value: 'unbind',
              label: '解除关联',
              icon: FLucideIcons.unlink,
            ),
        ],
      ],
    );
    if (!mounted) return;
    if (action != null && extra.any((item) => item.value == action)) {
      await onExtra?.call(action);
      return;
    }
    if (action == 'play') {
      await playLocalVideo(context, video, playlist: _playbackFiles());
      return;
    }
    if (owner != account || account == null) return;
    if (action == 'detail' && binding != null) {
      context.push('/item/$binding');
    } else if (action == 'bind') {
      final session = ref.read(supplementSessionProvider);
      final revision = session?.revision;
      final item = await Navigator.of(context).push<CatalogItem>(
        MaterialPageRoute(
          builder: (_) => LocalMovieMatchPage(
            owner: account,
            keyword: video.codes.firstOrNull ?? '',
          ),
        ),
      );
      if (mounted && owner == account && item != null) {
        await _run(
          () => repository.bind(
            video.id,
            account,
            item.id,
            summary: item,
            isCurrent: () =>
                mounted &&
                owner == account &&
                (!item.id.startsWith('javdb:') ||
                    (session?.revision == revision &&
                        ref.read(supplementAvailableProvider))),
          ),
        );
      }
    } else if (action == 'unbind') {
      await _run(() => repository.bind(video.id, account, null));
    }
  }

  Future<void> _playGroup(List<LocalVideo> files) async {
    final file = files.length == 1
        ? files.single
        : await chooseAppMenu<LocalVideo>(
            context,
            label: '选择本地文件',
            items: [
              for (final file in files)
                AppMenuItem(
                  value: file,
                  label: file.name,
                  enabled: file.available,
                ),
            ],
          );
    if (!mounted || file == null) return;
    if (!file.available) {
      inform(context, '文件已移走或删除，请重新扫描目录');
      return;
    }
    await playLocalVideo(
      context,
      file,
      playlist: _playbackFiles(selected: file),
    );
  }

  MovieSource? get source =>
      ref.read(supplementAvailableProvider) ? widget.source : null;
  final _metadata = <String, CatalogItem>{};
  bool _visible(LocalVideo file, String? account) {
    final binding = account == null ? null : file.bindings[account];
    if (widget.pendingOnly != (binding == null)) return false;
    if (binding == null) return true;
    final item = _metadata[binding] ?? repository.matches[account]?[binding];
    if (item != null && isRemovedOnlineContent(item)) return false;
    if (source == null) return true;
    final category = item == null
        ? (binding.startsWith('javbus:') ? MovieSource.regular : null)
        : localMovieSource(item);
    return (category ?? MovieSource.regular) == source;
  }

  List<LocalVideo> _playbackFiles({LocalVideo? selected}) {
    final account = owner;
    final seen = <String>{};
    return [
      for (final file in repository.videos)
        if (file.available &&
            _visible(file, account) &&
            (widget.groupId == null ||
                repository
                    .groupsFor(account)
                    .any(
                      (g) =>
                          g.id == widget.groupId && g.files.contains(file.id),
                    )) &&
            (widget.pendingOnly || seen.add(file.bindings[account] ?? file.id)))
          selected != null &&
                  account != null &&
                  file.bindings[account] != null &&
                  file.bindings[account] == selected.bindings[account]
              ? selected
              : file,
    ];
  }

  Future<void> _groupMenu(List<LocalVideo> files) async {
    if (files.any((v) => !v.available)) {
      final action = await chooseAppMenu<String>(
        context,
        label: '管理本地文件',
        items: const [
          AppMenuItem(value: 'files', label: '查看文件', icon: FLucideIcons.files),
          AppMenuItem(
            value: 'remove',
            label: '移除失效记录',
            icon: FLucideIcons.trash2,
            destructive: true,
          ),
        ],
      );
      if (!mounted || action == null) return;
      if (action == 'remove') return _removeMissing(files);
    }
    if (files.length == 1) return _fileMenu(files.single);
    final file = await chooseAppMenu<LocalVideo>(
      context,
      label: '管理本地文件',
      items: [
        for (final file in files) AppMenuItem(value: file, label: file.name),
      ],
    );
    if (mounted && file != null) await _fileMenu(file);
  }

  Future<String?> _groupName(String initial) => showDialog<String>(
    context: context,
    builder: (_) => _FilmGroupNameDialog(initial: initial),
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
        .groupsFor(account)
        .where((g) => g.id == group?.id)
        .firstOrNull;
    await _run(
      () => repository.saveFilmGroup(account, latest?.name ?? name, {
        ...selected,
        if (latest != null) ...latest.files.difference(visible),
      }, id: group?.id),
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
      items: const [
        AppMenuItem(
          value: 'members',
          label: '编辑成员',
          icon: FLucideIcons.listChecks,
        ),
        AppMenuItem(value: 'rename', label: '重命名', icon: FLucideIcons.pencil),
        AppMenuItem(
          value: 'dissolve',
          label: '解散影片组',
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
          .groupsFor(account)
          .where((g) => g.id == group.id)
          .firstOrNull;
      if (latest != null) {
        await _run(
          () => repository.saveFilmGroup(
            account,
            name,
            latest.files,
            id: group.id,
          ),
        );
      }
    }
    if (!mounted || owner != account) return;
    if (action == 'dissolve' &&
        await confirm(
          context,
          '解散「${group.name}」？',
          '成员回到影片列表，原文件和影片资料保留。',
          action: '解散',
        )) {
      if (!mounted || owner != account) return;
      await _run(() => repository.dissolveFilmGroup(account, group.id));
      if (mounted &&
          widget.groupId != null &&
          owner == account &&
          !repository.groupsFor(account).any((g) => g.id == group.id)) {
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

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(localMediaOwnerProvider);
    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) {
        if (widget.management) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('目录管理'),
              actions: [
                IconButton(
                  tooltip: '添加目录',
                  onPressed: busy ? null : _add,
                  icon: const Icon(FLucideIcons.folderPlus),
                ),
              ],
            ),
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: RefreshIndicator(
                  onRefresh: busy ? () async {} : _scan,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (busy) const LinearProgressIndicator(),
                      _feedback(),
                      const Text('添加存放影片的目录，手动扫描目录及子目录。仅访问你选择的目录，不移动或修改原文件。'),
                      if (repository.loaded && repository.directories.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('尚未添加目录'),
                        ),
                      for (final directory in repository.directories)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(FLucideIcons.folder),
                          title: Text(directory.name),
                          subtitle: Text(
                            '${directory.usesShizuku ? 'Shizuku · ' : ''}${repository.videos.where((v) => v.directory == directory.token).length} 个视频文件',
                          ),
                          trailing: IconButton(
                            tooltip: '管理目录',
                            onPressed: busy
                                ? null
                                : () => _directoryMenu(directory),
                            icon: const Icon(FLucideIcons.ellipsis),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        final groups = <String, List<LocalVideo>>{};
        for (final file in repository.videos) {
          final binding = account == null ? null : file.bindings[account];
          if (widget.pendingOnly != (binding == null)) continue;
          groups.putIfAbsent(binding ?? file.id, () => []).add(file);
        }
        final entries = groups.values.toList();
        if (widget.pendingOnly || account == null || entries.isEmpty) {
          return _library(entries, const {});
        }
        final key = '$account:${groups.keys.join('|')}';
        if (summaryKey != key) {
          summaryKey = key;
          summaries = ref.read(catalogProvider).summaries(groups.keys);
        }
        return FutureBuilder<List<CatalogItem>>(
          key: ValueKey(key),
          future: summaries,
          builder: (context, snapshot) {
            _metadata
              ..clear()
              ..addAll({
                ...?repository.matches[account],
                for (final item in snapshot.data ?? <CatalogItem>[])
                  if (localMovieSource(item) != null ||
                      repository.matches[account]?[item.id] == null)
                    item.id: item,
              });
            return _library(
              entries.where((g) => _visible(g.first, account)).toList(),
              _metadata,
            );
          },
        );
      },
    );
  }

  Widget _library(
    List<List<LocalVideo>> groups,
    Map<String, CatalogItem> metadata,
  ) {
    final pending = widget.pendingOnly;
    final account = owner;
    final showSource = ref.watch(supplementAvailableProvider);
    final contents = [
      for (final files in groups)
        (() {
          final file = files.first;
          final item = account == null
              ? null
              : metadata[file.bindings[account]];
          final id = pending ? file.id : file.bindings[account]!;
          return MovieCardContent(
            hasAction: true,
            title: item?.displayTitle ?? file.name,
            code: pending ? null : item?.movieCode ?? file.codes.firstOrNull,
            date: item?.releaseDate,
            tags: [
              if (showSource && catalogSource(id) != null) catalogSource(id)!,
            ],
            history: files.every((v) => !v.available)
                ? '文件已移走或删除'
                : files.length > 1
                ? '${files.length} 个文件'
                : null,
          );
        })(),
    ];
    Widget poster(List<LocalVideo> files) {
      final file = files.first;
      final item = account == null ? null : metadata[file.bindings[account]];
      return pending
          ? _LocalVideoPoster(video: file)
          : item?.coverUrl != null && item?.pageUrl != null
          ? CatalogImage(
              url: item!.coverUrl!,
              referer: item.pageUrl!,
              aspectRatio: null,
              fit: BoxFit.cover,
              borderRadius: BorderRadius.zero,
              maxDecodeWidth: 960,
            )
          : Icon(
              FLucideIcons.imageOff,
              color: context.theme.colors.mutedForeground,
            );
    }

    final entries = [
      for (var i = 0; i < groups.length; i++)
        _FilmEntry(groups[i], contents[i], poster(groups[i])),
    ];
    final virtual = repository.groupsFor(account);
    final current = widget.groupId == null
        ? null
        : virtual.where((g) => g.id == widget.groupId).firstOrNull;
    if (widget.groupId != null &&
        (current == null || widget.groupOwner != account)) {
      return Scaffold(
        appBar: AppBar(title: const Text('影片组')),
        body: const Center(child: Text('影片组已不存在或账号已切换')),
      );
    }
    final display = <_FilmEntry>[
      if (current != null)
        ...entries.where((e) => e.ids.any(current.files.contains))
      else ...[
        for (final group in virtual)
          if (entries.where((e) => e.ids.any(group.files.contains)).toList()
              case final members when members.isNotEmpty)
            _FilmEntry(
              [for (final e in members) ...e.files],
              MovieCardContent(
                hasAction: true,
                title: group.name,
                history: '影片组 · ${members.length} ${pending ? '个文件' : '部影片'}',
              ),
              _FilmGroupCover([for (final e in members) e.poster]),
              group: group,
            ),
        ...entries.where(
          (e) => !virtual.any((g) => e.ids.any(g.files.contains)),
        ),
      ],
    ];
    MovieGridMetrics? geometry;
    Object? geometryKey;
    final body = MovieCardGestures(
      child: RefreshIndicator(
        onRefresh: busy ? () async {} : _scan,
        child: CustomScrollView(
          key: PageStorageKey(
            'local-films:$account:$pending:${source?.name}:${widget.groupId}',
          ),
          primary: widget.nested ? true : null,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (current == null)
                      LocalResumeBanner(
                        files: repository.videos
                            .where((file) => _visible(file, account))
                            .toList(),
                        metadata: metadata,
                        owner: account,
                        onPlay: busy
                            ? null
                            : (file) => playLocalVideo(
                                context,
                                file,
                                playlist: _playbackFiles(selected: file),
                              ),
                      ),
                    if (busy) const LinearProgressIndicator(),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${pending ? '未匹配' : switch (source) {
                                    MovieSource.regular => '有码',
                                    MovieSource.fc2 => 'FC2',
                                    MovieSource.anime => '已匹配',
                                    null => '已匹配',
                                  }} · ${current == null ? groups.length : display.length} ${pending ? '个文件' : '部影片'}',
                            style: TextStyle(
                              color: context.theme.colors.mutedForeground,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        if (current == null)
                          TextButton.icon(
                            onPressed: busy || entries.isEmpty
                                ? null
                                : () => _editFilmGroup(entries),
                            icon: const Icon(FLucideIcons.folderPlus, size: 18),
                            label: const Text('新建组'),
                          ),
                      ],
                    ),
                    if (!pending &&
                        source == MovieSource.regular &&
                        groups.any((g) {
                          final id = g.first.bindings[account];
                          return id != null &&
                              id.startsWith('javdb:') &&
                              (metadata[id] == null ||
                                  localMovieSource(metadata[id]!) == null);
                        }))
                      const Text('部分影片分类待确认，扫描匹配后更新'),
                    _feedback(),
                  ],
                ),
              ),
            ),
            if (!repository.loaded)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (display.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 32,
                  ),
                  child: StatusView(
                    message: current != null
                        ? '当前分类下没有成员'
                        : repository.directories.isEmpty
                        ? '尚未添加影片目录'
                        : pending
                        ? '没有未匹配的影片'
                        : account == null
                        ? '有效登录后可匹配站点资料\n本地文件可在“未匹配”中播放'
                        : '还没有已匹配的影片',
                    action:
                        !pending &&
                            repository.videos.isNotEmpty &&
                            widget.onShowPending != null
                        ? '查看未匹配'
                        : '目录管理',
                    onAction:
                        !pending &&
                            repository.videos.isNotEmpty &&
                            widget.onShowPending != null
                        ? widget.onShowPending
                        : () => context.push('/me/local-media'),
                  ),
                ),
              )
            else
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  final size = movieTablet(context)
                      ? ref.watch(movieCardSizeProvider)
                      : MovieCardSize.medium;
                  final key = (
                    constraints.crossAxisExtent,
                    MediaQuery.of(context),
                    Theme.of(context),
                    size,
                  );
                  if (geometryKey != key) {
                    geometryKey = key;
                    geometry = MovieGridMetrics(
                      context,
                      constraints.crossAxisExtent,
                      size,
                      contents: [for (final entry in display) entry.content],
                    );
                  }
                  return SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
                    sliver: SliverGrid(
                      gridDelegate: geometry!.delegate,
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final entry = display[index];
                        return MovieCard(
                          trimPosterBorder: entry.group == null && !pending,
                          key: ValueKey(entry.id),
                          id: entry.id,
                          content: entry.content,
                          poster: entry.poster,
                          onTap: busy
                              ? null
                              : entry.group == null
                              ? () => _playGroup(entry.files)
                              : () => Navigator.of(context, rootNavigator: true)
                                    .push(
                                      MaterialPageRoute(
                                        builder: (_) => LocalMediaPage(
                                          pendingOnly: pending,
                                          source: source,
                                          groupId: entry.group!.id,
                                          groupOwner: account,
                                        ),
                                      ),
                                    ),
                          onLongPress: busy
                              ? null
                              : entry.group != null
                              ? () => _filmGroupMenu(entry.group!, entries)
                              : () => _entryMenu(entry, entries, current),
                          metadataAction: CardActionButton(
                            label: entry.group == null ? '管理本地文件' : '管理影片组',
                            onPressed: busy
                                ? null
                                : entry.group != null
                                ? () => _filmGroupMenu(entry.group!, entries)
                                : () => _entryMenu(entry, entries, current),
                          ),
                        );
                      }, childCount: display.length),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
    return current == null
        ? body
        : Scaffold(
            appBar: AppBar(
              title: Text(current.name),
              actions: [
                IconButton(
                  tooltip: '管理影片组',
                  onPressed: busy
                      ? null
                      : () => _filmGroupMenu(current, entries),
                  icon: const Icon(FLucideIcons.ellipsis),
                ),
              ],
            ),
            body: body,
          );
  }
}

class _LocalVideoPoster extends ConsumerWidget {
  const _LocalVideoPoster({required this.video});
  final LocalVideo video;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ref.watch(imageRetentionProvider);
    final placeholder = ColoredBox(
      color: context.theme.colors.muted,
      child: Center(
        child: Icon(
          video.available ? FLucideIcons.film : FLucideIcons.fileWarning,
          color: context.theme.colors.mutedForeground,
        ),
      ),
    );
    if (!video.available) return placeholder;
    return ColoredBox(
      color: context.theme.colors.muted,
      child: Image(
        key: ValueKey((scope, video.id, video.bytes, video.modified)),
        image: CachedBytesImage(
          identity: ('local-thumbnail', video.id, video.bytes, video.modified),
          scope: scope,
          load: () async {
            final bytes = await ref.read(
              localVideoThumbnailProvider(video).future,
            );
            if (bytes == null) throw StateError('Thumbnail unavailable');
            return bytes;
          },
        ),
        fit: BoxFit.contain,
        alignment: Alignment.center,
        frameBuilder: (_, child, frame, synchronous) =>
            synchronous || frame != null ? child : placeholder,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}

class LocalMovieMatchPage extends ConsumerStatefulWidget {
  const LocalMovieMatchPage({
    super.key,
    required this.owner,
    this.keyword = '',
  });
  final String owner, keyword;
  @override
  ConsumerState<LocalMovieMatchPage> createState() =>
      _LocalMovieMatchPageState();
}

class _LocalMovieMatchPageState extends ConsumerState<LocalMovieMatchPage> {
  late final input = TextEditingController(text: widget.keyword);
  MovieSearchController? searcher;
  late final session = ref.read(supplementSessionProvider);
  late final revision = session?.revision;
  late final supplemental = ref.read(supplementAvailableProvider);
  bool get valid =>
      ref.read(localMediaOwnerProvider) == widget.owner &&
      session?.revision == revision &&
      ref.read(supplementAvailableProvider) == supplemental;
  @override
  void initState() {
    super.initState();
    // Capture the session before the first request, including logged-out state.
    final _ = valid;
  }

  Future<void> search() async {
    if (!valid || searcher?.loading == true) return;
    final keyword = input.text.trim();
    if (keyword.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    searcher?.removeListener(changed);
    searcher?.dispose();
    final controller = MovieSearchController(
      ref.read(catalogProvider),
      keyword,
      MovieSearchType.all,
      MovieRange.all,
      includeBus: widget.owner.startsWith('javbus:'),
      includeSupplement: supplemental,
    )..addListener(changed);
    setState(() => searcher = controller);
    await controller.start();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    searcher?.removeListener(changed);
    searcher?.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(localMediaOwnerProvider);
    ref.watch(supplementAvailableProvider);
    ref.watch(supplementStatusProvider);
    final controller = searcher;
    final busy = controller?.loading == true;
    final matches = controller?.matches ?? <MovieSearchMatch>[];
    return Scaffold(
      appBar: AppBar(title: const Text('匹配影片')),
      body: !valid
          ? const Center(child: Text('会话已变化，请返回后重新登录'))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            FTextField(
                              control: .managed(controller: input),
                              label: const Text('番号或影片名称'),
                              onSubmit: (_) => search(),
                              enabled: !busy,
                            ),
                            const SizedBox(height: 12),
                            FButton(
                              onPress: busy ? null : search,
                              child: const Text('搜索影片'),
                            ),
                            if (busy)
                              const Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: LinearProgressIndicator(),
                              ),
                            if (controller?.hasErrors == true)
                              StatusView(
                                message: '部分查询未完成，已有结果保留。',
                                action: '重试',
                                onAction: busy ? null : controller!.retry,
                              ),
                          ],
                        ),
                      ),
                    ),
                    SliverList.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final item = matches[index].preferred;
                        return ListTile(
                          title: Text(item.displayTitle),
                          subtitle: Text(
                            catalogMovieCode(item) ?? item.subtitle,
                          ),
                          trailing: const Icon(FLucideIcons.link),
                          onTap: busy
                              ? null
                              : () {
                                  if (valid) Navigator.pop(context, item);
                                },
                        );
                      },
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: controller?.hasMore == true
                            ? FButton(
                                variant: .outline,
                                onPress: busy ? null : controller!.loadMore,
                                child: const Text('加载更多'),
                              )
                            : Text(
                                controller == null
                                    ? '输入关键词搜索，再选择要关联的影片。'
                                    : busy
                                    ? '正在查询…'
                                    : controller.hasErrors
                                    ? '查询未完成，已有结果保留。'
                                    : matches.isEmpty
                                    ? '没有找到影片，请调整关键词。'
                                    : '已显示全部结果',
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
