part of 'backup_page.dart';

String _mediaSummary(BackupPlan plan) =>
    !plan.includePictures && !plan.includeVideos
    ? '本地媒体仅备份记录'
    : '含${[if (plan.includePictures) '图片', if (plan.includeVideos) '视频'].join('和')}原文件';
Widget _checkRow(
  String label,
  bool on,
  VoidCallback tap, {
  String? value,
  String? detail,
}) => Padding(
  padding: EdgeInsets.symmetric(vertical: detail == null ? 1 : 8),
  child: SettingsRow(
    title: label,
    value: value,
    subtitle: detail,
    onTap: tap,
    trailing: Checkbox(value: on, onChanged: (_) => tap()),
  ),
);
Widget _fileRow(BackupFile f, VoidCallback tap) => SettingsRow(
  title: f.name,
  subtitle: '${f.date}\n${f.folder} · ${backupBytes(f.bytes)}',
  icon: FLucideIcons.fileCheck2,
  onTap: tap,
);

class _ContentPicker extends StatefulWidget {
  const _ContentPicker(this.plan, this.stats);
  final BackupPlan plan;
  final BackupEstimate stats;
  @override
  State<_ContentPicker> createState() => _ContentPickerState();
}

class _ContentPickerState extends State<_ContentPicker> {
  late final selected = widget.plan.modules.toSet();
  late bool photos = widget.plan.includePictures,
      videos = widget.plan.includeVideos;
  BackupPlan get value => widget.plan.change({
    'modules': selected.toList(),
    'includePictures': photos,
    'includeVideos': videos,
  });
  @override
  Widget build(BuildContext context) {
    final stats = widget.stats;
    final all = selected.length == backupChoices.length;
    return PageFrame(
      title: '备份内容',
      actions: [
        TextButton(
          onPressed: () => setState(() {
            if (all) {
              selected.clear();
              photos = videos = false;
            } else {
              selected.addAll(backupChoices.keys);
            }
          }),
          child: Text(all ? '取消全选' : '全选'),
        ),
      ],
      child: SettingsBody(
        children: [
          SettingsGroup(
            children: [
              for (final entry in backupChoices.entries) ...[
                _checkRow(
                  entry.value,
                  selected.contains(entry.key),
                  () => setState(() {
                    if (!selected.remove(entry.key)) {
                      selected.add(entry.key);
                    } else if (entry.key == 'local_media') {
                      photos = videos = false;
                    }
                  }),
                  value:
                      '${stats.counts[entry.key] ?? 0} ${entry.key == 'saved_images'
                          ? '张'
                          : entry.key == 'settings'
                          ? '项'
                          : '条'}',
                  detail: backupDescriptions[entry.key],
                ),
                if (entry.key == 'local_media' && selected.contains(entry.key))
                  Padding(
                    padding: const EdgeInsets.only(left: 20),
                    child: Column(
                      children: [
                        _checkRow(
                          '图片原文件',
                          photos,
                          () => setState(() => photos = !photos),
                          value:
                              '${stats.pictures} 张 · ${backupBytes(stats.pictureBytes)}',
                        ),
                        _checkRow(
                          '视频原文件',
                          videos,
                          () => setState(() => videos = !videos),
                          value:
                              '${stats.videos} 部 · ${backupBytes(stats.videoBytes)}',
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
          if (selected.contains('local_media'))
            _BackupNote(
              photos || videos
                  ? '只复制勾选的原文件，保留原目录中的图片和视频。'
                  : '本地媒体只备份记录。换机后可重新关联原文件。',
            ),
          SettingsField('预计大小', '约 ${backupBytes(stats.bytes(value))}，另含记录'),
          FButton(
            onPress: selected.isEmpty
                ? null
                : () => Navigator.pop(context, value),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }
}

class _ConfirmExport extends StatelessWidget {
  const _ConfirmExport(this.plan, this.bytes, this.old, this.free);
  final BackupPlan plan;
  final int bytes, old, free;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '确认备份',
    child: SettingsBody(
      children: [
        SettingsGroup(
          title: plan.name,
          children: [
            SettingsField('备份方式', plan.update ? '更新已有备份' : '每次新建备份'),
            SettingsRow(
              title: '备份内容',
              subtitle: plan.modules.map((m) => backupChoices[m]).join('、'),
            ),
            if (plan.modules.contains('local_media'))
              SettingsField('本地媒体', _mediaSummary(plan)),
            SettingsRow(
              title: '目标目录',
              subtitle: plan.folderName,
              icon: FLucideIcons.folder,
            ),
          ],
        ),
        SettingsGroup(
          title: '存储空间',
          children: [
            SettingsField('所选原文件', backupBytes(bytes)),
            SettingsField(
              '临时及输出空间',
              '约 ${backupBytes(bytes * 3 + old * 2 + 64 * 1024 * 1024)}',
            ),
            SettingsField('本机可用空间', backupBytes(free)),
          ],
        ),
        if (plan.update && old > 0 && plan.modules.contains('local_media'))
          const _BackupNote('更新会按当前选择重新打包本地媒体，未选的原文件将从这份备份移除。'),
        if (plan.update &&
            plan.lastFile != null &&
            plan.modules.contains('saved_images'))
          const _BackupNote('覆盖更新会从备份中移除已取消收藏的图片。'),
        const _BackupNote(
          '将复制本机、访客及所有账号的所选内容，保留各自归属。收藏图片包含原图。生成的 .jnext 文件未加密，请妥善保管。',
        ),
        FButton(
          onPress: () => Navigator.pop(context, true),
          child: const Text('开始备份'),
        ),
        const SizedBox(height: 12),
        FButton(
          variant: FButtonVariant.outline,
          onPress: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
      ],
    ),
  );
}

class _DeletePlan extends StatefulWidget {
  const _DeletePlan(this.plan, this.files);
  final BackupPlan plan;
  final List<BackupFile> files;
  @override
  State<_DeletePlan> createState() => _DeletePlanState();
}

class _DeletePlanState extends State<_DeletePlan> {
  bool remove = false;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '删除备份方案',
    child: SettingsBody(
      children: [
        SettingsGroup(
          children: [
            SettingsRow(title: widget.plan.name, subtitle: '删除后将停止此方案的自动备份。'),
          ],
        ),
        if (widget.files.isNotEmpty)
          SettingsGroup(
            title: '关联文件',
            children: [
              _checkRow(
                '同时删除可访问的备份',
                remove,
                () => setState(() => remove = !remove),
                value:
                    '${widget.files.length} 份 · ${backupBytes(widget.files.fold<int>(0, (sum, f) => sum + f.bytes))}',
              ),
            ],
          ),
        _BackupNote(
          remove ? '这些备份将被删除，操作无法撤销。待处理文件仍会保留。' : '已生成的文件保留在「备份文件」中。',
        ),
        FButton(
          onPress: () => Navigator.pop(context, remove),
          child: Text(remove ? '删除方案和文件' : '仅删除方案'),
        ),
        const SizedBox(height: 12),
        FButton(
          variant: FButtonVariant.outline,
          onPress: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    ),
  );
}

class _FileBrowser extends StatefulWidget {
  const _FileBrowser(this.repo, this.initial);
  final BackupRepository repo;
  final BackupFile? initial;
  @override
  State<_FileBrowser> createState() => _FileBrowserState();
}

class _FileBrowserState extends State<_FileBrowser> {
  List<BackupFile>? rows;
  bool busy = false;
  bool verified = false;
  late BackupFile? chosen = widget.initial;
  late final AppLifecycleListener lifecycle;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: () {
        if (!busy && ModalRoute.of(context)?.isCurrent == true) {
          verified = false;
          unawaited(refresh());
        }
      },
    );
    unawaited(refresh());
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    final request = ++generation;
    final updated = await widget.repo.files();
    if (mounted && request == generation) {
      setState(() {
        rows = updated;
        chosen = updated
            .where((f) => f.token == chosen?.token && f.available)
            .firstOrNull;
      });
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        inform(context, e is BackupFailure ? e.message : '操作未完成，请核对文件名和目录权限');
      }
    } finally {
      if (mounted) {
        await refresh();
        if (mounted) setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = chosen;
    if (f != null) {
      return PageFrame(
        title: '备份详情',
        child: SettingsBody(
          children: [
            SettingsGroup(
              children: [
                SettingsRow(title: f.name, icon: FLucideIcons.fileCheck2),
                SettingsField('备份时间', f.date),
                SettingsField('文件大小', backupBytes(f.bytes)),
                SettingsField(
                  '文件状态',
                  f.row['partial'] == true
                      ? '部分内容缺失'
                      : verified
                      ? '已通过校验'
                      : '可访问',
                ),
                SettingsRow(
                  title: '保存位置',
                  subtitle: f.folder,
                  icon: FLucideIcons.folderOpen,
                ),
                SettingsRow(
                  title: verified ? '重新校验' : '校验文件',
                  icon: FLucideIcons.fileCheck2,
                  onTap: busy
                      ? null
                      : () => run(() async {
                          verified = false;
                          final task = widget.repo.inspect(
                            plan: f.plan,
                            token: f.token,
                          );
                          await _backupRoute(
                            context,
                            _BackupProgress(
                              repository: widget.repo,
                              task: task,
                              inspecting: true,
                              restoring: true,
                            ),
                          );
                          final bundle = await task;
                          if (bundle == null) return;
                          await widget.repo.discard(bundle);
                          verified = true;
                          if (context.mounted) inform(context, '文件校验通过');
                        }),
                ),
                if (f.row['count'] != null)
                  SettingsField('记录', '${f.row['count']} 条'),
              ],
            ),
            FButton(
              onPress: busy ? null : () => Navigator.pop(context, f),
              child: const Text('恢复备份'),
            ),
            const SizedBox(height: 12),
            FButton(
              variant: FButtonVariant.outline,
              onPress: busy
                  ? null
                  : () => run(() async {
                      await widget.repo.platform.call('shareBackup', {
                        'plan': f.plan.id,
                        'file': f.token,
                      });
                    }),
              child: const Text('分享文件'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      if (await confirm(
                        context,
                        '删除备份文件？',
                        '将删除 ${f.folder} 中的 ${f.name}。此操作无法撤销。',
                        action: '删除文件',
                      )) {
                        await widget.repo.deleteFile(f);
                        if (context.mounted) Navigator.pop(context);
                      }
                    }),
              child: const Text('删除备份文件'),
            ),
          ],
        ),
      );
    }
    final available = rows?.where((f) => f.available).toList() ?? [],
        others = rows?.where((f) => !f.available).toList() ?? [];
    return PageFrame(
      title: '备份文件',
      actions: [
        IconButton(
          onPressed: busy ? null : refresh,
          icon: const Icon(FLucideIcons.refreshCw),
          tooltip: '刷新',
        ),
      ],
      child: SettingsBody(
        children: [
          if (rows == null)
            const Center(child: CircularProgressIndicator())
          else if (rows!.isEmpty)
            const _BackupNote('暂无已登记的备份文件'),
          if (available.isNotEmpty)
            SettingsGroup(
              title: '可用',
              children: [
                for (final file in available)
                  _fileRow(file, () async {
                    final restore = await _backupRoute<BackupFile>(
                      context,
                      _FileBrowser(widget.repo, file),
                    );
                    if (!context.mounted) return;
                    if (restore != null) {
                      Navigator.pop(context, restore);
                    } else {
                      await refresh();
                    }
                  }),
              ],
            ),
          if (others.isNotEmpty)
            SettingsGroup(
              title: '需要处理',
              children: [
                for (final file in others)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SettingsRow(
                          title: file.status,
                          subtitle:
                              '${file.name}\n${file.date} · ${file.folder}',
                        ),
                        const _BackupNote('请选择存放同名备份文件的目录。'),
                        FButton(
                          variant: FButtonVariant.outline,
                          onPress: busy
                              ? null
                              : () => run(() async {
                                  final folder = await widget.repo.platform
                                      .pickFolder();
                                  if (folder != null) {
                                    await widget.repo.relocate(file, folder);
                                  }
                                }),
                          child: Text(
                            file.state == 'denied' ? '重新授权目录' : '重新定位文件',
                          ),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => run(() async {
                                  if (await confirm(
                                    context,
                                    '仅移除备份记录？',
                                    '将从列表移除「${file.name}」。不会删除实际文件，也不会释放文件占用的空间。',
                                    action: '仅移除记录',
                                  )) {
                                    await widget.repo.forgetFile(file);
                                  }
                                }),
                          child: const Text('仅移除记录'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          if (others.isNotEmpty) const _BackupNote('仅统计当前能读取的文件。待处理文件不会自动删除。'),
        ],
      ),
    );
  }
}
