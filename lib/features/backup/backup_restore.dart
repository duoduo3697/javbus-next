part of 'backup_page.dart';

class BackupRestorePage extends ConsumerStatefulWidget {
  const BackupRestorePage({super.key, required this.bundle});
  final BackupBundle bundle;
  @override
  ConsumerState<BackupRestorePage> createState() => _BackupRestorePageState();
}

class _BackupRestorePageState extends ConsumerState<BackupRestorePage> {
  late final repo = ref.read(backupRepositoryProvider);
  late final bundle = importable(widget.bundle);
  late final keys = bundle.modules.keys.map(categoryOf).toSet();
  late final selected = {...keys};
  MediaLinks? links;
  Map<String, dynamic>? folder;
  bool working = false;
  Set<String> get modules => bundle.modules.keys
      .where((m) => selected.contains(categoryOf(m)))
      .toSet();
  bool get media => selected.contains('local_media');
  bool get needsFolder =>
      media && links != null && assetsOf(bundle).any(links!.copy);
  @override
  void initState() {
    super.initState();
    unawaited(refresh());
  }

  Future<void> refresh() async {
    try {
      final result = await repo.resolveMedia(bundle);
      if (mounted) setState(() => links = result);
    } catch (_) {
      if (mounted) inform(context, '无法匹配本机媒体，请检查目录');
    }
  }

  Future<void> preview() async {
    setState(() => working = true);
    try {
      final options = links ?? MediaLinks();
      final report = await repo.preview(bundle, modules, options);
      final workspace = await repo.platform.workspace();
      if (!mounted) return;
      final overwrite = await _backupRoute<bool>(
        context,
        _PreviewPage(
          report,
          media ? assetsOf(bundle).where(options.pending).length : 0,
          workspace,
        ),
      );
      if (!mounted || overwrite == null) return;
      final task = repo.restore(
        bundle,
        modules,
        mediaLinks: options,
        videoFolder: folder?['token'] as String?,
        preferBackup: overwrite,
      );
      await _backupRoute(
        context,
        _BackupProgress(repository: repo, task: task, restoring: true),
      );
      await task;
      if (!mounted) return;
      ref.invalidate(savedImagesRepositoryProvider);
      ref.invalidate(savedImagesProvider);
      ref.invalidate(localMediaProvider);
      ref.invalidate(browsingProvider);
      ref.invalidate(makerFollowsProvider);
      ref.invalidate(themeProvider);
      ref.invalidate(movieCardSizeProvider);
      ref.invalidate(movieRangeProvider);
      ref.invalidate(dbMovieRangeProvider);
      ref.invalidate(historyProvider);
      ref.invalidate(fc2HistoryProvider);
      ref.read(siteLinksProvider).reloadLocal();
      ref.read(localDataRevisionProvider.notifier).changed();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        inform(context, e is BackupFailure ? e.message : '恢复未完成，请检查备份文件');
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = keys.length == selected.length;
    final assets = assetsOf(bundle);
    final old = widget.bundle.modules.keys.any(
      (k) => k == 'online_favorites' || k == 'pending_submissions',
    );
    return PageFrame(
      title: '恢复预览',
      actions: [
        if (keys.isNotEmpty)
          TextButton(
            onPressed: working
                ? null
                : () => setState(() {
                    if (all) {
                      selected.clear();
                    } else {
                      selected.addAll(keys);
                    }
                  }),
            child: Text(all ? '取消全选' : '全选'),
          ),
      ],
      child: SettingsBody(
        children: [
          SettingsGroup(
            children: [
              SettingsRow(
                title: repo.selectedName ?? '备份文件',
                subtitle: DateTime.parse(bundle.updated)
                    .toLocal()
                    .toString()
                    .split('.')
                    .first,
                icon: FLucideIcons.fileCheck2,
              ),
              SettingsRow(
                title: '数据归属',
                icon: FLucideIcons.users,
                subtitle: bundle.owners.map(backupOwnerLabel).join('、'),
              ),
            ],
          ),
          if (keys.isNotEmpty)
            SettingsGroup(
              title: '恢复内容',
              children: [
                for (final k in backupChoices.keys.where(keys.contains))
                  _checkRow(
                    backupChoices[k]!,
                    selected.contains(k),
                    () => setState(() {
                      if (!selected.remove(k)) selected.add(k);
                    }),
                    value:
                        '${k == 'local_media' ? assets.length : bundle.modules.entries.where((e) => categoryOf(e.key) == k).fold<int>(0, (n, e) => n + e.value.length)} ${k == 'saved_images' ? '张' : '条'}',
                    detail: k != 'local_media'
                        ? null
                        : assets.any((r) => r.data['mediaPath'] != null)
                        ? '可选择复制原件或关联已有文件'
                        : '仅含记录，需关联本机原文件',
                  ),
              ],
            )
          else
            const _BackupNote('此备份没有可恢复的内容。'),
          if (media)
            SettingsGroup(
              children: [
                for (final kind in ['picture', 'video'])
                  if (assets.any(
                    (r) => r.kind == kind && r.data['mediaPath'] != null,
                  ))
                    _checkRow(
                      kind == 'picture' ? '图片原文件' : '视频原文件',
                      links?.copyKinds.contains(kind) == true,
                      () {
                        if (links != null) {
                          setState(() {
                            if (!links!.copyKinds.remove(kind)) {
                              links!.copyKinds.add(kind);
                            }
                          });
                        }
                      },
                      value: backupBytes(
                        assets
                            .where(
                              (r) =>
                                  r.kind == kind && r.data['mediaPath'] != null,
                            )
                            .fold<int>(
                              0,
                              (sum, r) => sum + (r.data['bytes'] as int),
                            ),
                      ),
                    ),
                SettingsRow(
                  title: '关联本地媒体',
                  icon: FLucideIcons.link,
                  value: links == null
                      ? '重新检查'
                      : '已找到 ${links!.matched.length} 条',
                  onTap: () async {
                    if (links == null) {
                      await refresh();
                      return;
                    }
                    final value = await _backupRoute<MediaLinks>(
                      context,
                      _LinkMedia(bundle, links!),
                    );
                    if (value != null && mounted) setState(() => links = value);
                  },
                ),
                if (needsFolder)
                  SettingsRow(
                    title: '原文件恢复目录',
                    subtitle: folder?['name'] as String? ?? '选择目录，将新建独立文件夹',
                    icon: FLucideIcons.folder,
                    onTap: () async {
                      try {
                        final f = await repo.platform.pickFolder();
                        if (f != null && mounted) setState(() => folder = f);
                      } catch (_) {
                        if (context.mounted) inform(context, '无法选择目录');
                      }
                    },
                  ),
              ],
            ),
          if (old || bundle.partial || bundle.unsupported.isNotEmpty)
            SettingsGroup(
              title: '未包含或已跳过',
              children: [
                if (old)
                  const SettingsRow(
                    title: '旧版站内收藏和待核对记录',
                    subtitle: '站内收藏由平台同步。待核对记录不会重新提交。',
                  ),
                for (final entry in bundle.omissions) SettingsRow(title: entry),
                if (bundle.unsupported.isNotEmpty)
                  SettingsRow(
                    title: '不支持的内容',
                    subtitle: bundle.unsupported.join('、'),
                  ),
              ],
            ),
          const _BackupNote('账号记录按原归属恢复。登录状态、目录授权和站内收藏不随备份导入。'),
          FButton(
            onPress:
                working ||
                    selected.isEmpty ||
                    media && links == null ||
                    needsFolder && folder == null
                ? null
                : preview,
            child: Text(working ? '正在核对…' : '预览恢复结果'),
          ),
        ],
      ),
    );
  }
}

class _PreviewPage extends StatefulWidget {
  const _PreviewPage(this.report, this.pending, this.workspace);
  final RestorePreview report;
  final int pending;
  final Map<String, dynamic> workspace;
  @override
  State<_PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<_PreviewPage> {
  bool overwrite = false;
  @override
  Widget build(BuildContext context) {
    final report = widget.report, free = widget.workspace['freeBytes'] as int;
    return PageFrame(
      title: '确认恢复',
      child: SettingsBody(
        children: [
          SettingsGroup(
            title: '预计合并结果',
            children: [
              SettingsField('新增记录', '${report.added} 条'),
              SettingsField('跳过重复', '${report.duplicates} 条'),
              if (report.repaired > 0)
                SettingsField('待修复原图', '${report.repaired} 张'),
              if (report.differences.isNotEmpty)
                SettingsRow(
                  title: '冲突记录',
                  icon: FLucideIcons.files,
                  value: '${report.differences.length} 条',
                  subtitle: overwrite ? '优先使用备份' : '保留本机内容',
                  onTap: () async {
                    final choice = await _backupRoute<bool>(
                      context,
                      _ConflictPage(report, overwrite),
                    );
                    if (choice != null && mounted) {
                      setState(() => overwrite = choice);
                    }
                  },
                ),
              if (widget.pending > 0)
                SettingsField('待关联媒体', '${widget.pending} 条'),
            ],
          ),
          SettingsGroup(
            children: [
              SettingsField('预计还需空间', backupBytes(report.space)),
              SettingsField('本机可用空间', backupBytes(free)),
            ],
          ),
          _BackupNote(
            free < report.space
                ? '空间不足，请减少恢复内容或释放存储空间。'
                : '本机独有的数据会保留。恢复不会修改网站收藏，也不会发送任何草稿。',
          ),
          FButton(
            onPress: free < report.space
                ? null
                : () => Navigator.pop(context, overwrite),
            child: const Text('开始恢复'),
          ),
        ],
      ),
    );
  }
}

class _ConflictPage extends StatefulWidget {
  const _ConflictPage(this.preview, this.value);
  final RestorePreview preview;
  final bool value;
  @override
  State<_ConflictPage> createState() => _ConflictPageState();
}

class _ConflictPageState extends State<_ConflictPage> {
  late bool value = widget.value;
  String label(String text) => switch (text) {
    'dark' => '深色',
    'light' => '浅色',
    'system' => '跟随系统',
    _ => text.length > 64 ? '${text.substring(0, 64)}…' : text,
  };
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '处理冲突',
    child: SettingsBody(
      children: [
        SettingsGroup(
          title: '遇到不同内容时',
          children: [
            for (final pick in [false, true])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: SettingsRow(
                  title: pick ? '优先使用备份' : '保留本机内容',
                  subtitle: pick ? '用备份替换有冲突的记录，保留本机独有的数据。' : '只补充本机缺少的记录。',
                  trailing: Icon(
                    value == pick
                        ? FLucideIcons.circleDot
                        : FLucideIcons.circle,
                    color: value == pick
                        ? context.theme.colors.primary
                        : context.theme.colors.mutedForeground,
                    size: 20,
                  ),
                  onTap: () => setState(() => value = pick),
                ),
              ),
          ],
        ),
        SettingsGroup(
          title: '${widget.preview.differences.length} 条冲突',
          children: [
            for (final d in widget.preview.differences)
              SettingsRow(
                title: d.title,
                subtitle:
                    '${value ? '' : '✓ '}本机  ${label(d.local)}\n${value ? '✓ ' : ''}备份  ${label(d.incoming)}',
              ),
          ],
        ),
        const _BackupNote('选择仅对本次恢复生效。'),
        FButton(
          onPress: () => Navigator.pop(context, value),
          child: const Text('确定'),
        ),
      ],
    ),
  );
}

class _LinkMedia extends ConsumerStatefulWidget {
  const _LinkMedia(this.bundle, this.initial);
  final BackupBundle bundle;
  final MediaLinks initial;
  @override
  ConsumerState<_LinkMedia> createState() => _LinkMediaState();
}

class _LinkMediaState extends ConsumerState<_LinkMedia> {
  late MediaLinks links = MediaLinks()
    ..matched.addAll(widget.initial.matched)
    ..candidates.addAll(widget.initial.candidates)
    ..unresolved.addAll(widget.initial.unresolved)
    ..copyKinds = {...widget.initial.copyKinds};
  bool busy = false;
  @override
  void initState() {
    super.initState();
    unawaited(
      ref.read(localMediaProvider).load().catchError((Object e) {
        if (mounted) inform(context, '读取本地媒体失败，请检查目录授权');
      }),
    );
  }

  Future<void> add() async {
    setState(() => busy = true);
    try {
      final media = ref.read(localMediaProvider);
      final dir = await media.platform.pickDirectory();
      if (dir == null) return;
      await media.add(dir);
      await media.scan(dir);
      if (!mounted) return;
      final updated = await ref
          .read(backupRepositoryProvider)
          .resolveMedia(widget.bundle);
      updated.copyKinds = links.copyKinds;
      links = updated;
    } catch (_) {
      if (mounted) inform(context, '无法读取原文件目录');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final files = assetsOf(widget.bundle);
    final missing = files.where(
      (r) => links.pending(r) && (links.candidates[r.id] ?? []).isEmpty,
    );
    return PageFrame(
      title: '关联本地媒体',
      child: SettingsBody(
        children: [
          SettingsGroup(
            title: '原文件目录',
            children: [
              for (final dir in ref.read(localMediaProvider).directories)
                SettingsRow(title: dir.name, icon: FLucideIcons.folder),
              SettingsRow(
                title: busy ? '正在扫描…' : '添加目录',
                icon: FLucideIcons.plus,
                onTap: busy ? null : add,
              ),
            ],
          ),
          SettingsGroup(
            title: '匹配结果',
            children: [
              SettingsField('已匹配', '${links.matched.length} 条'),
              if (missing.isNotEmpty)
                SettingsRow(
                  title: '未找到原文件',
                  icon: FLucideIcons.search,
                  subtitle: missing
                      .take(4)
                      .map((r) => r.data['name'])
                      .join('、'),
                  value: '${missing.length} 条',
                ),
              for (final e in links.candidates.entries.where(
                (e) => e.value.isNotEmpty,
              ))
                SettingsRow(
                  title: links.unresolved[e.key]!,
                  icon: FLucideIcons.file,
                  subtitle: links.matched[e.key] == null
                      ? '${e.value.length} 个候选'
                      : '已匹配',
                  onTap: () async {
                    final id = await _backupRoute<String>(
                      context,
                      PageFrame(
                        title: '选择原文件',
                        child: SettingsBody(
                          children: [
                            SettingsGroup(
                              children: [
                                for (final v in e.value)
                                  SettingsRow(
                                    title: v.name,
                                    icon: FLucideIcons.file,
                                    subtitle: v.parent,
                                    value: backupBytes(v.bytes),
                                    onTap: () => Navigator.pop(context, v.id),
                                  ),
                                SettingsRow(
                                  title: '取消关联',
                                  icon: FLucideIcons.unlink,
                                  onTap: () => Navigator.pop(context, ''),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                    if (mounted && id != null) {
                      setState(
                        () => links.choose(
                          e.key,
                          e.value.where((v) => v.id == id).firstOrNull,
                        ),
                      );
                    }
                  },
                ),
            ],
          ),
          const _BackupNote('只关联能确认的原文件，未匹配记录可以稍后处理。添加的目录会保留在本地媒体中。'),
          FButton(
            onPress: busy ? null : () => Navigator.pop(context, links),
            child: Text('确认关联 ${links.matched.length} 条'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              MediaLinks()..copyKinds = links.copyKinds,
            ),
            child: const Text('暂不关联'),
          ),
        ],
      ),
    );
  }
}
