import 'dart:async';

import 'package:flutter/rendering.dart' show SliverConstraints;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/catalog_source.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/film_group.dart';
import '../../shared/widgets/cached_bytes_image.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/image_retention.dart';
import '../../shared/widgets/movie_cards.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../../shared/widgets/zoom_gallery.dart';
import '../javdb/supplement_state.dart';
import '../profile/profile_widgets.dart';
import '../profile/settings_components.dart';
import '../search/movie_search_controller.dart';
import 'local_media_matcher.dart';
import 'local_media_repository.dart';
import 'local_player_page.dart';
import 'local_resume_banner.dart';
import 'shizuku_directory_page.dart';

part 'local_film_group_actions.dart';
part 'local_film_group_pages.dart';
part 'local_pictures.dart';
part 'local_movie_match_page.dart';

class LocalMediaPage extends ConsumerStatefulWidget {
  const LocalMediaPage({
    super.key,
    this.management = false,
    this.pendingOnly = false,
    this.pictures = false,
    this.nested = false,
    this.onShowPending,
    this.source,
    this.groupId,
    this.groupOwner,
  });
  final bool management, pendingOnly, nested;
  final MovieSource? source;
  final bool pictures;
  final String? groupId, groupOwner;
  final VoidCallback? onShowPending;
  @override
  ConsumerState<LocalMediaPage> createState() => _LocalMediaPageState();
}

// The repository replaces each immutable list independently. A progress or
// error notification alone doesn't change the number of indexed files.
class _DirectoryCounts {
  List<LocalVideo> _files = const [];
  final _counts = <String, int>{};

  Map<String, int> forFiles(List<LocalVideo> files) {
    if (identical(files, _files)) return _counts;
    _counts.clear();
    for (final file in files) {
      final token = file.directory;
      _counts[token] = (_counts[token] ?? 0) + 1;
    }
    _files = files;
    return _counts;
  }
}

class _LocalMediaPageState extends ConsumerState<LocalMediaPage> {
  late final repository = ref.read(localMediaProvider);
  late final _videoCounts = _DirectoryCounts();
  late final _imageCounts = _DirectoryCounts();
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
    final match = !widget.pictures;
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
      if (mounted && match) await _match();
    });
  }

  Future<void> _scan() => _run(() async {
    final match = !widget.pictures;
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
    if (mounted && match) await _match();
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
    final match = !widget.pictures;
    await repository.scan(directory);
    if (mounted && match) await _match();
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
          '仅移除本地索引和授权，不会删除原视频或图片。',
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
    final group = widget.groupId == null
        ? null
        : repository
              .groupsFor(account)
              .where((g) => g.id == widget.groupId)
              .firstOrNull;
    return [
      for (final file in repository.videos)
        if (file.available &&
            _visible(file, account) &&
            (widget.groupId == null ||
                group?.files.contains(file.id) == true) &&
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

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(localMediaOwnerProvider);
    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) {
        if (widget.management) {
          final videos = _videoCounts.forFiles(repository.videos);
          final images = _imageCounts.forFiles(repository.images);
          return PageFrame(
            title: '目录管理',
            maxWidth: SettingsMetrics.detailWidth,
            actions: [
              IconButton(
                tooltip: '添加目录',
                onPressed: busy ? null : _add,
                icon: const Icon(FLucideIcons.folderPlus),
              ),
            ],
            child: PullRefresh(
              onRefresh: busy ? () async {} : _scan,
              child: SettingsBody(
                children: [
                  if (busy) const ListProgress.linear(),
                  _feedback(),
                  SettingsGroup(
                    title: '本地目录',
                    children: [
                      if (repository.loaded && repository.directories.isEmpty)
                        const SettingsRow(title: '尚未添加目录'),
                      for (final directory in repository.directories)
                        SettingsRow(
                          title: directory.name,
                          icon: FLucideIcons.folder,
                          subtitle:
                              '${directory.usesShizuku ? 'Shizuku · ' : ''}${videos[directory.token] ?? 0} 个视频文件 · ${images[directory.token] ?? 0} 张图片',
                          onTap: busy ? null : () => _directoryMenu(directory),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text(
                      '仅访问你选择的目录，不移动或修改原文件。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.6,
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        if (widget.pictures) return _pictures(account);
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
        appBar: AppBar(title: const Text('片单')),
        body: const Center(child: Text('片单已不存在或账号已切换')),
      );
    }
    final display = current == null
        ? _groupedFilms(entries, virtual, pending: pending)
        : entries.where((e) => e.ids.any(current.files.contains)).toList();
    final body = MovieCardGestures(
      child: PullRefresh(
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
                    if (busy) const ListProgress.linear(),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${pending ? '未匹配影片' : switch (source) {
                                    MovieSource.regular => '有码',
                                    MovieSource.fc2 => 'FC2',
                                    MovieSource.anime => '已匹配影片',
                                    null => '已匹配影片',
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
                            label: const Text('新建片单'),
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
                  child: Center(child: ListProgress()),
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
                        ? '尚未添加本地目录'
                        : pending
                        ? '没有未匹配的影片'
                        : account == null
                        ? '有效登录后可匹配站点资料\n本地文件可在“未匹配影片”中播放'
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
              _LocalFilmGrid(
                key: ValueKey(account),
                entries: display,
                itemBuilder: (context, index) {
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
                        : () => Navigator.of(context, rootNavigator: true).push(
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
                      label: entry.group == null ? '管理本地文件' : '管理片单',
                      onPressed: busy
                          ? null
                          : entry.group != null
                          ? () => _filmGroupMenu(entry.group!, entries)
                          : () => _entryMenu(entry, entries, current),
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
                  tooltip: '管理片单',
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

class _LocalFilmGrid extends ConsumerStatefulWidget {
  const _LocalFilmGrid({
    super.key,
    required this.entries,
    required this.itemBuilder,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 80),
    this.contentAt,
    this.filtered = false,
    this.emptyMessage,
  });
  final List<_FilmEntry> entries;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsets padding;
  final MovieCardContent Function(int)? contentAt;
  final bool filtered;
  final String? emptyMessage;

  @override
  ConsumerState<_LocalFilmGrid> createState() => _LocalFilmGridState();
}

class _LocalFilmGridState extends ConsumerState<_LocalFilmGrid> {
  MovieGridMetrics? _complete, _visible;
  SliverConstraints? _viewport;
  Object? _layout;

  @override
  void didUpdateWidget(_LocalFilmGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    final entries = widget.entries;
    if (identical(entries, oldWidget.entries) &&
        widget.contentAt == oldWidget.contentAt) {
      return;
    }
    if (entries.length != oldWidget.entries.length) {
      _viewport = null;
      _layout = null;
      return;
    }
    for (var i = 0; i < entries.length; i++) {
      final old = oldWidget.entries[i];
      if (old.id != entries[i].id) {
        _viewport = null;
        _layout = null;
        return;
      }
      final content = widget.contentAt?.call(i) ?? entries[i].content;
      if (!content.sameLayout(oldWidget.contentAt?.call(i) ?? old.content)) {
        _layout = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tablet = movieTablet(context);
    final size = tablet
        ? ref.watch(movieCardSizeProvider)
        : MovieCardSize.medium;
    final entries = widget.entries;
    if (entries.isEmpty && widget.emptyMessage != null) {
      _visible = null;
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: Text(widget.emptyMessage!)),
      );
    }
    final style = (
      tablet,
      size,
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
      Theme.of(context).textTheme.bodyMedium,
    );
    // Install fresh action callbacks on updates, even when row heights match.
    Widget? grid;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final before = _viewport;
        _viewport = constraints;
        final width = constraints.crossAxisExtent;
        if (before?.crossAxisExtent == width && grid != null) return grid!;
        final previous = _visible;
        final layout = (width, style);
        if (_layout != layout || previous == null) {
          _layout = layout;
          _visible = MovieGridMetrics.indexed(
            context,
            width,
            size,
            ids: [for (final entry in entries) entry.id],
            count: entries.length,
            contentAt: widget.contentAt ?? (index) => entries[index].content,
            previous: _complete,
          );
        }
        final metrics = _visible!;
        // Keep the full set of measurements while the selection is filtered.
        if (!widget.filtered) _complete = metrics;
        final correction = const MovieGridAnchor().correction(
          context,
          before,
          constraints,
          previous,
          metrics,
          widget.padding,
        );
        return grid = GridScrollCorrection(
          correction: correction,
          child: SliverPadding(
            padding: widget.padding,
            sliver: SliverGrid(
              gridDelegate: metrics.delegate,
              delegate: SliverChildBuilderDelegate(
                widget.itemBuilder,
                childCount: entries.length,
              ),
            ),
          ),
        );
      },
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
          video.available
              ? (video.isImage ? FLucideIcons.image : FLucideIcons.film)
              : FLucideIcons.fileWarning,
          color: context.theme.colors.mutedForeground,
        ),
      ),
    );
    if (!video.available) return placeholder;
    final source = localVideoThumbnailProvider(video);
    final image = CachedBytesImage(
      identity: ('local-thumbnail', video.id, video.bytes, video.modified),
      scope: scope,
      load: () async {
        final bytes = await ref.read(source.future);
        if (bytes == null) throw StateError('Thumbnail unavailable');
        return bytes;
      },
    );
    // Subscribe on a miss so leaving the grid cancels a queued read. A warm
    // bitmap still paints synchronously without re-reading the file.
    if (!image.isCached && ref.watch(source).asData?.value == null) {
      return placeholder;
    }
    return ColoredBox(
      color: context.theme.colors.muted,
      child: Image(
        key: ValueKey((scope, video.id, video.bytes, video.modified)),
        image: image,
        fit: video.isImage ? BoxFit.cover : BoxFit.contain,
        alignment: Alignment.center,
        frameBuilder: (_, child, frame, synchronous) =>
            synchronous || frame != null ? child : placeholder,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}
