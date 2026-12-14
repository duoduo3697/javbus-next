import '../javdb/supplement_state.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../search/movie_search_controller.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/movie_cards.dart';
import '../../shared/widgets/content_widgets.dart';
import '../profile/profile_widgets.dart';
import 'local_media_repository.dart';
import 'local_media_matcher.dart';
import 'shizuku_directory_page.dart';

import 'package:go_router/go_router.dart';

import 'local_player_page.dart';

class LocalMediaPage extends ConsumerStatefulWidget {
  const LocalMediaPage({
    super.key,
    this.management = false,
    this.pendingOnly = false,
    this.nested = false,
    this.onShowPending,
    this.source,
  });
  final bool management, pendingOnly, nested;
  final MovieSource? source;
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
    if (action == 'scan') {
      await _run(() async {
        await repository.scan(directory);
        await _match();
      });
    }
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

  Future<void> _fileMenu(LocalVideo video) async {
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
    if (binding == null || source == null) return true;
    final item = _metadata[binding] ?? repository.matches[account]?[binding];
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
          return Scaffold(
            appBar: AppBar(
              title: const Text('目录管理'),
              actions: [
                IconButton(
                  tooltip: '扫描并匹配',
                  onPressed: busy ? null : _scan,
                  icon: const Icon(FLucideIcons.refreshCw),
                ),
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
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (busy) const LinearProgressIndicator(),
                    if (message != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(message!),
                      ),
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
    return MovieCardGestures(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: RefreshIndicator(
            onRefresh: busy ? () async {} : _scan,
            child: CustomScrollView(
              key: PageStorageKey(
                'local-films:$account:$pending:${source?.name}',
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
                        const LocalPlaybackBanner(),
                        if (busy) const LinearProgressIndicator(),
                        Text(
                          '${pending ? '未匹配' : switch (source) {
                                  MovieSource.regular => '有码',
                                  MovieSource.fc2 => 'FC2',
                                  MovieSource.anime => '动漫',
                                  null => '已匹配',
                                }} · ${groups.length} ${pending ? '个文件' : '部影片'}',
                          style: TextStyle(
                            color: context.theme.colors.mutedForeground,
                            fontSize: 13,
                          ),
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
                        if (message != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(message!),
                          ),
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
                else if (groups.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 32,
                      ),
                      child: StatusView(
                        message: repository.directories.isEmpty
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
                    builder: (context, constraints) => SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
                      sliver: SliverGrid(
                        gridDelegate: MovieGridMetrics(
                          context,
                          constraints.crossAxisExtent,
                          movieTablet(context)
                              ? ref.watch(movieCardSizeProvider)
                              : MovieCardSize.medium,
                          hasTags:
                              !pending &&
                              ref.watch(supplementAvailableProvider),
                          hasCode: !pending,
                          hasDate: !pending,
                          hasHistory: groups.any(
                            (files) =>
                                files.length > 1 ||
                                files.every((v) => !v.available),
                          ),
                        ).delegate,
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final files = groups[index];
                          final file = files.first;
                          final item = account == null
                              ? null
                              : metadata[file.bindings[account]];
                          return MovieCard(
                            trimPosterBorder: !pending,
                            key: ValueKey(
                              pending ? file.id : file.bindings[account],
                            ),
                            id: pending ? file.id : file.bindings[account]!,
                            title: item?.displayTitle ?? file.name,
                            code: pending
                                ? null
                                : item?.movieCode ?? file.codes.firstOrNull,
                            date: item?.releaseDate,
                            history: files.every((v) => !v.available)
                                ? '文件已移走或删除'
                                : files.length > 1
                                ? '${files.length} 个文件'
                                : null,
                            poster: pending
                                ? _LocalVideoPoster(video: file)
                                : item?.coverUrl != null &&
                                      item?.pageUrl != null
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
                                  ),
                            onTap: busy ? null : () => _playGroup(files),
                            trailing: IconButton(
                              tooltip: '管理本地文件',
                              onPressed: busy ? null : () => _groupMenu(files),
                              icon: const Icon(FLucideIcons.ellipsis, size: 20),
                            ),
                          );
                        }, childCount: groups.length),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocalVideoPoster extends ConsumerWidget {
  const _LocalVideoPoster({required this.video});
  final LocalVideo video;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(localVideoThumbnailProvider(video)).asData?.value;
    final placeholder = ColoredBox(
      color: context.theme.colors.muted,
      child: Center(
        child: Icon(
          video.available ? FLucideIcons.film : FLucideIcons.fileWarning,
          color: context.theme.colors.mutedForeground,
        ),
      ),
    );
    if (bytes == null) return placeholder;
    return ColoredBox(
      color: context.theme.colors.muted,
      child: Image.memory(
        bytes,
        fit: BoxFit.contain,
        alignment: Alignment.center,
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
