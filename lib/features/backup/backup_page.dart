import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/local_data_revision.dart';
import '../../shared/data/site_links.dart';
import '../../shared/widgets/movie_cards.dart';
import '../library/maker_follows.dart';
import '../javdb/supplement_favorites.dart';
import '../forum/saved_images_repository.dart';
import '../local_media/local_media_repository.dart';
import '../profile/profile_repository.dart';
import '../profile/profile_widgets.dart';
import '../profile/settings_components.dart';
import 'backup_models.dart';
import 'backup_repository.dart';

Future<T?> _backupRoute<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(
      MaterialPageRoute(
        builder: (_) => SettingsDetailScope(hideHeader: false, child: page),
      ),
    );

String backupOwnerLabel(String id) => switch (id) {
  'device' => '本机',
  'cinema:guest' => '影视资料库访客',
  'javbus:guest' => '旧访客',
  'guest' => '旧本地记录',
  _ => '${id.startsWith('javdb:') ? '补充' : '主站'}账号 ${id.split(':').last}',
};
String backupSchedule(BackupPlan p) => p.automatic
    ? '${switch (p.frequency) {
        'weekly' => '每周${['一', '二', '三', '四', '五', '六', '日'][p.weekday - 1]}',
        'monthly' => '每月 ${p.day} 日',
        _ => '每天',
      }} ${p.hour.toString().padLeft(2, '0')}:${p.minute.toString().padLeft(2, '0')}'
    : '手动';

class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});
  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  late final repository = ref.read(backupRepositoryProvider);
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    try {
      await repository.initializeForeground();
    } catch (_) {
      error = '备份方案读取失败';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> edit([BackupPlan? plan]) async {
    final person = ref.read(profileProvider).asData?.value;
    await _backupRoute(
      context,
      BackupPlanEditor(
        plan:
            plan ??
            BackupPlan(
              id: backupId(),
              name: '',
              owners: [
                'device',
                'cinema:guest',
                if (person?.signedIn == true) person!.owner,
              ],
              modules: const ['saved_images'],
            ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> import() async {
    try {
      final future = repository.inspect();
      await _backupRoute(
        context,
        _BackupProgress(
          repository: repository,
          task: future,
          restoring: true,
          inspecting: true,
        ),
      );
      final bundle = await future;
      if (bundle == null || !mounted) return;
      try {
        await _backupRoute(context, BackupRestorePage(bundle: bundle));
      } finally {
        await repository.discard(bundle);
      }
    } catch (e) {
      if (mounted) inform(context, e is BackupFailure ? e.message : '备份读取未完成');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: repository,
    builder: (context, _) => PageFrame(
      title: '备份与恢复',
      maxWidth: SettingsMetrics.detailWidth,
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: StatusView(
                message: error!,
                action: '重试',
                onAction: () {
                  setState(() {
                    loading = true;
                    error = null;
                  });
                  unawaited(load());
                },
              ),
            )
          : SettingsBody(
              children: [
                SettingsGroup(
                  children: [
                    SettingsRow(
                      title: '从备份恢复',
                      value: '.jnext 文件',
                      icon: FLucideIcons.folderOpen,
                      onTap: repository.busy ? null : import,
                    ),
                  ],
                ),
                const _ImportedPendingEntry(),
                SettingsGroup(
                  title: '备份方案',
                  children: [
                    if (repository.plans.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Text('暂无备份方案', style: TextStyle(fontSize: 14)),
                      ),
                    for (final p in repository.plans)
                      SettingsRow(
                        title: p.name,
                        subtitle:
                            '${p.update ? '更新已有备份' : '每次新建备份'}${p.status == null ? '' : ' · ${p.status}'}',
                        value: backupSchedule(p),
                        onTap: repository.busy ? null : () => edit(p),
                      ),
                  ],
                ),
                FButton(
                  onPress: repository.busy ? null : edit,
                  child: const Text('新建方案'),
                ),
              ],
            ),
    ),
  );
}

class BackupPlanEditor extends ConsumerStatefulWidget {
  const BackupPlanEditor({super.key, required this.plan});
  final BackupPlan plan;
  @override
  ConsumerState<BackupPlanEditor> createState() => _BackupPlanEditorState();
}

class _BackupPlanEditorState extends ConsumerState<BackupPlanEditor> {
  late BackupPlan plan = widget.plan;
  late final name = TextEditingController(text: plan.name);
  late final repository = ref.read(backupRepositoryProvider);
  bool saving = false;
  bool get valid =>
      name.text.trim().isNotEmpty &&
      plan.folder.isNotEmpty &&
      plan.owners.isNotEmpty &&
      plan.modules.isNotEmpty;
  @override
  void initState() {
    super.initState();
    name.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool get existing => repository.plans.any((p) => p.id == plan.id);
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<bool> save({bool close = true}) async {
    if (saving) return false;
    setState(() => saving = true);
    try {
      plan = plan.change({'name': name.text.trim()});
      await repository.savePlan(plan);
      plan = repository.plans.firstWhere((p) => p.id == plan.id);
      if (mounted && close) Navigator.pop(context);
      return true;
    } catch (e) {
      if (mounted) {
        inform(context, e is BackupFailure ? e.message : '方案未保存，请重试');
      }
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> run() async {
    if (!await save(close: false) || !mounted) return;
    final snapshot = await repository.data.storage.backupSnapshot();
    var bytes = 0;
    if (plan.modules.contains('local_media') &&
        snapshot.records['local-media/index-v1'] != null) {
      final index = backupMap(
        jsonDecode(snapshot.records['local-media/index-v1']!),
      );
      for (final j in index['videos'] as List) {
        final video = LocalVideo.fromJson(backupMap(j));
        if (plan.selectedVideos.isEmpty ||
            plan.selectedVideos.contains(video.id)) {
          bytes += video.bytes;
        }
      }
    }
    final old = plan.update && plan.files.isNotEmpty
        ? plan.files.last['bytes'] as int? ?? 0
        : 0;
    final estimated = bytes * 3 + old * 2;
    if (!mounted ||
        !await confirm(
          context,
          '开始备份？',
          '将所选范围保存为一个未加密的 .jnext 文件，图片与视频包含原文件。${estimated > 0 ? '临时与输出空间保守估计约 ${backupBytes(estimated)}，还需计入收藏图片和元数据。' : ''}Android 需临时暂存视频以读取系统授权目录，任务结束会清除暂存。不移动原文件。',
          action: '开始备份',
        )) {
      return;
    }
    if (!mounted) return;
    await execute(false);
  }

  Future<void> execute(bool skip) async {
    try {
      final task = repository.export(plan, skipMissing: skip);
      await _backupRoute(
        context,
        _BackupProgress(repository: repository, task: task),
      );
      await task;
      if (!mounted) return;
      final updated = repository.plans
          .where((p) => p.id == plan.id)
          .firstOrNull;
      if (updated != null) setState(() => plan = updated);
    } catch (e) {
      if (!mounted) return;
      final message = e is BackupFailure ? e.message : '备份未完成';
      if (!skip &&
          message.contains('明确跳过') &&
          await confirm(
            context,
            '跳过不可读取的原文件？',
            '$message。生成的备份会标为“不完整”，并列出缺失项。',
            action: '跳过并备份',
          )) {
        if (mounted) await execute(true);
      } else if (mounted) {
        inform(context, message);
      }
    }
  }

  Future<void> scopes() async {
    try {
      final snapshot = await repository.data.storage.backupSnapshot();
      final values = repository.data.owners(snapshot).toList()..sort();
      if (!mounted) return;
      final selected = await _backupRoute<Set<String>>(
        context,
        _BackupChoices(
          title: '备份范围',
          choices: {for (final id in values) id: backupOwnerLabel(id)},
          selected: plan.owners.toSet(),
        ),
      );
      if (mounted && selected != null) {
        setState(() => plan = plan.change({'owners': selected.toList()}));
      }
    } catch (_) {
      if (mounted) inform(context, '本机范围读取失败，请重试');
    }
  }

  Future<void> modules() async {
    final result = await _backupRoute<Set<String>>(
      context,
      _BackupChoices(
        title: '备份内容',
        choices: backupModules,
        selected: plan.modules.toSet(),
        subtitles: const {
          'saved_images': '原图与 GIF',
          'local_media': '视频原文件、分组与播放进度',
          'pending_submissions': '只恢复待核对记录，不重新提交',
          'online_favorites': '只恢复本机快照，不改站内收藏',
        },
      ),
    );
    if (mounted && result != null) {
      setState(() => plan = plan.change({'modules': result.toList()}));
    }
  }

  Future<void> videos() async {
    try {
      final snapshot = await repository.data.storage.backupSnapshot();
      final index = backupMap(
        jsonDecode(snapshot.records['local-media/index-v1'] ?? '{"videos":[]}'),
      );
      final files = (index['videos'] as List)
          .map((v) => LocalVideo.fromJson(backupMap(v)))
          .toList();
      if (!mounted) return;
      if (files.isEmpty) {
        inform(context, '本机尚无已登记的视频');
        return;
      }
      final selected = await _backupRoute<Set<String>>(
        context,
        _BackupChoices(
          title: '选择视频',
          choices: {for (final v in files) v.id: v.name},
          subtitles: {for (final v in files) v.id: backupBytes(v.bytes)},
          selected: plan.selectedVideos.isEmpty
              ? files.map((v) => v.id).toSet()
              : plan.selectedVideos.toSet(),
        ),
      );
      if (mounted && selected != null) {
        setState(
          () => plan = plan.change({'selectedVideos': selected.toList()}),
        );
      }
    } catch (_) {
      if (mounted) inform(context, '视频索引读取失败');
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: existing ? '编辑备份方案' : '新建备份方案',
    maxWidth: SettingsMetrics.detailWidth,
    child: SettingsBody(
      children: [
        _BackupInput(label: '方案名称', controller: name, maxLength: 40),
        SettingsGroup(
          title: '备份方式',
          children: [
            for (final (value, label) in [(true, '更新已有备份'), (false, '每次新建备份')])
              SettingsRow(
                title: label,
                trailing: Icon(
                  plan.update == value
                      ? FLucideIcons.circleDot
                      : FLucideIcons.circle,
                  size: 20,
                  color: plan.update == value
                      ? context.theme.colors.primary
                      : context.theme.colors.mutedForeground,
                ),
                onTap: saving
                    ? null
                    : () => setState(
                        () => plan = plan.change({
                          'update': value,
                          'lastFile': value == widget.plan.update
                              ? widget.plan.lastFile
                              : null,
                        }),
                      ),
              ),
          ],
        ),
        SettingsGroup(
          title: '内容',
          children: [
            SettingsRow(
              title: '备份范围',
              value: '${plan.owners.length} 项',
              subtitle: plan.owners.map(backupOwnerLabel).join('、'),
              onTap: saving ? null : scopes,
            ),
            SettingsRow(
              title: '备份内容',
              value: '${plan.modules.length} 项',
              subtitle: plan.modules.map((id) => backupModules[id]).join('、'),
              onTap: saving ? null : modules,
            ),
            if (plan.modules.contains('local_media'))
              SettingsRow(
                title: '视频选择',
                value: plan.selectedVideos.isEmpty
                    ? '全部已登记视频'
                    : '${plan.selectedVideos.length} 个',
                onTap: saving ? null : videos,
              ),
            SettingsRow(
              title: '目标目录',
              value: plan.folderName.isEmpty ? '选择目录' : plan.folderName,
              icon: FLucideIcons.folderOpen,
              onTap: saving
                  ? null
                  : () async {
                      try {
                        final folder = await repository.platform.pickFolder();
                        if (mounted && folder != null) {
                          setState(
                            () => plan = plan.change({
                              'folder': folder['token'],
                              'folderName': folder['name'],
                              if (folder['token'] != plan.folder)
                                'lastFile': null,
                            }),
                          );
                        }
                      } catch (_) {
                        if (context.mounted) inform(context, '目录选择未完成，请重试');
                      }
                    },
            ),
          ],
        ),
        SettingsGroup(
          title: '自动备份',
          children: [
            SettingsRow(
              title: '自动执行',
              trailing: Switch(
                value: plan.automatic,
                onChanged: saving
                    ? null
                    : (v) {
                        if (v && !repository.automaticSupported) {
                          inform(context, '当前系统未开放自动备份，请使用手动备份');
                          return;
                        }
                        setState(() => plan = plan.change({'automatic': v}));
                      },
              ),
            ),
            if (plan.automatic)
              SettingsRow(
                title: '执行计划',
                value: backupSchedule(plan),
                onTap: saving
                    ? null
                    : () async {
                        final result = await _backupRoute<BackupPlan>(
                          context,
                          _BackupSchedulePage(plan: plan),
                        );
                        if (mounted && result != null) {
                          setState(() => plan = result);
                        }
                      },
              ),
          ],
        ),
        if (plan.automatic) _BackupNote('系统根据电量与后台限制安排执行，可能晚于计划时间。大视频建议在前台备份。'),
        if (!plan.update)
          SettingsGroup(
            title: '保留数量',
            children: [
              DropdownButtonFormField<int>(
                initialValue: plan.keep,
                decoration: const InputDecoration(border: InputBorder.none),
                items: [
                  for (final (v, l) in [
                    (0, '保留全部'),
                    (3, '最近 3 份'),
                    (5, '最近 5 份'),
                    (10, '最近 10 份'),
                  ])
                    DropdownMenuItem(value: v, child: Text(l)),
                ],
                onChanged: saving
                    ? null
                    : (v) => setState(() => plan = plan.change({'keep': v})),
              ),
            ],
          )
        else
          const _BackupNote('未选模块与账号保持不变，App 中删除的内容仍留在备份中。'),
        if (plan.status != null)
          SettingsGroup(
            title: '最近执行',
            children: [
              SettingsField('结果', plan.status!),
              if (plan.lastRun != null)
                SettingsField(
                  '时间',
                  DateTime.parse(plan.lastRun!)
                      .toLocal()
                      .toString()
                      .split('.')
                      .first,
                ),
            ],
          ),
        if (existing) ...[
          FButton(
            onPress: saving || repository.busy || !valid ? null : run,
            child: const Text('立即备份'),
          ),
          const SizedBox(height: 12),
        ],
        FButton(
          variant: existing ? FButtonVariant.outline : FButtonVariant.primary,
          onPress: saving || !valid ? null : save,
          child: Text(saving ? '正在保存…' : '保存方案'),
        ),
        if (existing)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!await confirm(
                        context,
                        '删除此备份方案？',
                        '自动安排同时关闭，已经生成的备份文件保留。',
                        action: '删除方案',
                      )) {
                        return;
                      }
                      try {
                        await repository.removePlan(plan);
                        if (context.mounted) Navigator.pop(context);
                      } catch (_) {
                        if (context.mounted) inform(context, '方案删除未完成');
                      }
                    },
              child: Text(
                '删除方案',
                style: TextStyle(color: context.theme.colors.primary),
              ),
            ),
          ),
      ],
    ),
  );
}

class _BackupInput extends StatelessWidget {
  const _BackupInput({
    required this.label,
    required this.controller,
    this.maxLength,
  });
  final String label;
  final TextEditingController controller;
  final int? maxLength;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 25),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: context.theme.colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          maxLength: maxLength,
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: context.theme.colors.card,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: context.theme.colors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: context.theme.colors.border),
            ),
          ),
        ),
      ],
    ),
  );
}

class _BackupNote extends StatelessWidget {
  const _BackupNote(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 0, 2, 25),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        height: 1.8,
        color: context.theme.colors.mutedForeground,
      ),
    ),
  );
}

class _BackupChoices extends StatefulWidget {
  const _BackupChoices({
    required this.title,
    required this.choices,
    required this.selected,
    this.subtitles = const {},
  });
  final String title;
  final Map<String, String> choices, subtitles;
  final Set<String> selected;
  @override
  State<_BackupChoices> createState() => _BackupChoicesState();
}

class _BackupChoicesState extends State<_BackupChoices> {
  late final selected = {...widget.selected};
  @override
  Widget build(BuildContext context) => PageFrame(
    title: widget.title,
    maxWidth: SettingsMetrics.detailWidth,
    child: SettingsBody(
      children: [
        SettingsGroup(
          children: [
            for (final e in widget.choices.entries)
              SettingsRow(
                title: e.value,
                subtitle: widget.subtitles[e.key],
                trailing: Checkbox(
                  value: selected.contains(e.key),
                  onChanged: (_) => setState(() {
                    if (!selected.remove(e.key)) selected.add(e.key);
                  }),
                ),
                onTap: () => setState(() {
                  if (!selected.remove(e.key)) selected.add(e.key);
                }),
              ),
          ],
        ),
        FButton(
          onPress: selected.isEmpty
              ? null
              : () => Navigator.pop(context, selected),
          child: const Text('确定'),
        ),
      ],
    ),
  );
}

class _BackupSchedulePage extends StatefulWidget {
  const _BackupSchedulePage({required this.plan});
  final BackupPlan plan;
  @override
  State<_BackupSchedulePage> createState() => _BackupSchedulePageState();
}

class _BackupSchedulePageState extends State<_BackupSchedulePage> {
  late BackupPlan plan = widget.plan;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '执行计划',
    maxWidth: SettingsMetrics.detailWidth,
    child: SettingsBody(
      children: [
        SettingsGroup(
          title: '频率',
          children: [
            for (final (value, label) in [
              ('daily', '每天'),
              ('weekly', '每周'),
              ('monthly', '每月'),
            ])
              SettingsRow(
                title: label,
                trailing: Icon(
                  plan.frequency == value
                      ? FLucideIcons.circleDot
                      : FLucideIcons.circle,
                  size: 20,
                  color: plan.frequency == value
                      ? context.theme.colors.primary
                      : context.theme.colors.mutedForeground,
                ),
                onTap: () =>
                    setState(() => plan = plan.change({'frequency': value})),
              ),
          ],
        ),
        if (plan.frequency == 'weekly')
          SettingsGroup(
            title: '星期',
            children: [
              DropdownButtonFormField<int>(
                initialValue: plan.weekday,
                items: [
                  for (var i = 1; i <= 7; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(
                        '星期${['一', '二', '三', '四', '五', '六', '日'][i - 1]}',
                      ),
                    ),
                ],
                onChanged: (v) =>
                    setState(() => plan = plan.change({'weekday': v})),
              ),
            ],
          ),
        if (plan.frequency == 'monthly')
          SettingsGroup(
            title: '日期',
            children: [
              DropdownButtonFormField<int>(
                initialValue: plan.day,
                items: [
                  for (var i = 1; i <= 28; i++)
                    DropdownMenuItem(value: i, child: Text('每月 $i 日')),
                ],
                onChanged: (v) =>
                    setState(() => plan = plan.change({'day': v})),
              ),
            ],
          ),
        SettingsGroup(
          children: [
            SettingsRow(
              title: '时间',
              value:
                  '${plan.hour.toString().padLeft(2, '0')}:${plan.minute.toString().padLeft(2, '0')}',
              onTap: () async {
                final value = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay(hour: plan.hour, minute: plan.minute),
                );
                if (mounted && value != null) {
                  setState(
                    () => plan = plan.change({
                      'hour': value.hour,
                      'minute': value.minute,
                    }),
                  );
                }
              },
            ),
            SettingsRow(
              title: '仅充电时执行',
              trailing: Switch(
                value: plan.charging,
                onChanged: (v) =>
                    setState(() => plan = plan.change({'charging': v})),
              ),
            ),
          ],
        ),
        const _BackupNote('系统安排执行，可能晚于计划时间。错过的安排在条件满足后只补做一次。'),
        FButton(
          onPress: () => Navigator.pop(context, plan),
          child: const Text('确定'),
        ),
      ],
    ),
  );
}

class BackupRestorePage extends ConsumerStatefulWidget {
  const BackupRestorePage({super.key, required this.bundle});
  final BackupBundle bundle;
  @override
  ConsumerState<BackupRestorePage> createState() => _BackupRestorePageState();
}

class _BackupRestorePageState extends ConsumerState<BackupRestorePage> {
  late final selected = widget.bundle.modules.keys.toSet();
  Map<String, dynamic>? folder;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: '恢复备份',
    maxWidth: SettingsMetrics.detailWidth,
    child: SettingsBody(
      children: [
        SettingsGroup(
          children: [
            SettingsField(
              '数据归属',
              widget.bundle.owners.map(backupOwnerLabel).join('、'),
            ),
            SettingsField(
              '备份时间',
              DateTime.parse(widget.bundle.updated)
                  .toLocal()
                  .toString()
                  .split('.')
                  .first,
            ),
          ],
        ),
        if (widget.bundle.partial)
          SettingsGroup(
            title: '不完整备份',
            children: [
              for (final omission in widget.bundle.omissions)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(omission, style: const TextStyle(fontSize: 13)),
                ),
            ],
          ),
        if (widget.bundle.unsupported.isNotEmpty)
          _BackupNote(
            '当前版本不支持：${widget.bundle.unsupported.join('、')}。只会恢复下方明确选择的独立模块。',
          ),
        SettingsGroup(
          title: '恢复内容',
          children: [
            for (final e in widget.bundle.modules.entries)
              SettingsRow(
                title: backupModules[e.key]!,
                subtitle: '${e.value.length} 条记录',
                trailing: Checkbox(
                  value: selected.contains(e.key),
                  onChanged: (_) => setState(() {
                    if (!selected.remove(e.key)) selected.add(e.key);
                  }),
                ),
                onTap: () => setState(() {
                  if (!selected.remove(e.key)) selected.add(e.key);
                }),
              ),
          ],
        ),
        if (selected.contains('local_media'))
          SettingsGroup(
            children: [
              SettingsRow(
                title: '视频恢复目录',
                value: folder?['name'] as String? ?? '选择目录',
                icon: FLucideIcons.folderOpen,
                onTap: () async {
                  try {
                    final value = await ref
                        .read(backupRepositoryProvider)
                        .platform
                        .pickFolder();
                    if (mounted && value != null) {
                      setState(() => folder = value);
                    }
                  } catch (_) {
                    if (context.mounted) inform(context, '目录选择未完成');
                  }
                },
              ),
            ],
          ),
        const _BackupNote(
          '合并恢复：重复项跳过，冲突保留本机内容。图片恢复到应用专属目录，视频在所选位置新建独立目录。站内收藏快照只恢复到本机，登录与目录授权不会从备份恢复。',
        ),
        FButton(
          onPress:
              selected.isEmpty ||
                  (selected.contains('local_media') && folder == null)
              ? null
              : () async {
                  if (widget.bundle.unsupported.isNotEmpty &&
                      !await confirm(
                        context,
                        '只恢复支持的内容？',
                        '不支持的模块保留在原备份中，本次不会恢复。',
                        action: '恢复所选内容',
                      )) {
                    return;
                  }
                  if (!context.mounted) return;
                  final repository = ref.read(backupRepositoryProvider);
                  try {
                    final task = repository.restore(
                      widget.bundle,
                      selected,
                      videoFolder: folder?['token'] as String?,
                    );
                    await _backupRoute(
                      context,
                      _BackupProgress(
                        repository: repository,
                        task: task,
                        restoring: true,
                      ),
                    );
                    await task;
                    ref.invalidate(savedImagesRepositoryProvider);
                    ref.invalidate(savedImagesProvider);
                    ref.invalidate(localMediaProvider);
                    ref.invalidate(browsingProvider);
                    ref.invalidate(importedBackupPendingProvider);
                    if (selected.contains('online_favorites')) {
                      ref.invalidate(favoritesProvider);
                      ref.invalidate(supplementSavedProvider);
                      ref.invalidate(supplementActorsProvider);
                      ref.invalidate(makerFollowsProvider);
                    }
                    if (selected.contains('settings')) {
                      ref.invalidate(themeProvider);
                      ref.invalidate(movieCardSizeProvider);
                      ref.invalidate(movieRangeProvider);
                      ref.invalidate(historyProvider);
                      ref.invalidate(fc2HistoryProvider);
                      ref.read(siteLinksProvider).reloadLocal();
                    }
                    ref.read(localDataRevisionProvider.notifier).changed();
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    if (context.mounted) {
                      inform(context, e is BackupFailure ? e.message : '恢复未完成');
                    }
                  }
                },
          child: const Text('开始恢复'),
        ),
      ],
    ),
  );
}

class _ImportedPendingEntry extends ConsumerWidget {
  const _ImportedPendingEntry();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner =
        ref.watch(profileProvider).asData?.value.owner ?? 'javbus:guest';
    final records = ref
        .watch(importedBackupPendingProvider(owner))
        .asData
        ?.value;
    if (records == null || records.isEmpty) return const SizedBox.shrink();
    return SettingsGroup(
      children: [
        SettingsRow(
          title: '恢复的待核对记录',
          value: '${records.length} 条',
          onTap: () => _backupRoute(context, const _ImportedPendingPage()),
        ),
      ],
    );
  }
}

class _ImportedPendingPage extends ConsumerWidget {
  const _ImportedPendingPage();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner =
        ref.watch(profileProvider).asData?.value.owner ?? 'javbus:guest';
    return PageFrame(
      title: '待核对记录',
      maxWidth: SettingsMetrics.detailWidth,
      child: ref
          .watch(importedBackupPendingProvider(owner))
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => const Center(child: StatusView(message: '记录读取失败')),
            data: (records) => SettingsBody(
              children: [
                const _BackupNote('这些记录来自备份，不代表网站已接受提交；不会自动重新发送。'),
                if (records.isEmpty) const StatusView(message: '暂无待核对记录'),
                for (final raw in records.values)
                  _PendingRecord(
                    value: backupMap(jsonDecode(raw)),
                    owner: owner,
                  ),
              ],
            ),
          ),
    );
  }
}

class _PendingRecord extends StatelessWidget {
  const _PendingRecord({required this.value, required this.owner});
  final Map<String, dynamic> value;
  final String owner;
  @override
  Widget build(BuildContext context) {
    if (value['owner'] != owner) return const SizedBox.shrink();
    final kind = value['kind'] as String, data = backupMap(value['value']);
    final post = (data['target'] as Map?)?['postId'] as String?;
    final uid = data['uid'] as String?;
    return SettingsGroup(
      title: switch (kind) {
        'pm-pending' => '私信提交',
        'post-pending' => '主题提交',
        _ => '回复提交',
      },
      children: [
        if (data['title'] is String)
          SettingsField('标题', data['title'] as String),
        if (data['draftId'] is String)
          SettingsField('草稿 ID', data['draftId'] as String),
        if (uid != null) SettingsField('对方 UID', uid),
        if (data['message'] is String || data['body'] is String)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: SelectableText(
              (data['message'] ?? data['body']) as String,
              style: const TextStyle(fontSize: 14, height: 1.8),
            ),
          ),
        if (post != null && RegExp(r'^javbus:post:\d+$').hasMatch(post))
          SettingsRow(
            title: '打开原帖核对',
            onTap: () => context.push('/post/$post'),
          ),
        if (uid != null && RegExp(r'^\d+$').hasMatch(uid))
          SettingsRow(
            title: '打开对话核对',
            onTap: () => context.push('/me/chat/javbus:user:$uid'),
          ),
      ],
    );
  }
}

class _BackupProgress extends StatefulWidget {
  const _BackupProgress({
    required this.repository,
    required this.task,
    this.restoring = false,
    this.inspecting = false,
  });
  final BackupRepository repository;
  final Future<Object?> task;
  final bool restoring, inspecting;
  @override
  State<_BackupProgress> createState() => _BackupProgressState();
}

class _BackupProgressState extends State<_BackupProgress> {
  bool finished = false;
  String? failure;
  @override
  void initState() {
    super.initState();
    widget.task.then(
      (_) {
        if (mounted) {
          if (widget.inspecting) {
            Navigator.pop(context);
          } else {
            setState(() => finished = true);
          }
        }
      },
      onError: (Object e) {
        if (mounted) {
          setState(() {
            finished = true;
            failure = e is BackupFailure ? e.message : '任务未完成';
          });
        }
      },
    );
  }

  Future<void> stop() async {
    if (!await confirm(
      context,
      '取消任务？',
      '原文件与上一份有效备份保留，已经完成的恢复记录不会回退。',
      action: '停止任务',
    )) {
      return;
    }
    await widget.repository.cancel();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.repository,
    builder: (context, _) {
      final a = widget.repository.activity;
      return PopScope(
        canPop: finished,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(stop());
        },
        child: PageFrame(
          title: widget.restoring ? '恢复备份' : '备份任务',
          maxWidth: SettingsMetrics.detailWidth,
          child: SettingsBody(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Icon(
                  finished && failure == null
                      ? FLucideIcons.check
                      : FLucideIcons.archiveRestore,
                  size: 32,
                  color: context.theme.colors.primary,
                ),
              ),
              Text(
                failure ?? a.message,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),
              if (!finished) ...[
                LinearProgressIndicator(
                  value: a.progress == 0 ? null : a.progress,
                ),
                const SizedBox(height: 12),
                Text(
                  '${(a.progress * 100).round()}%',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
                const SizedBox(height: 24),
              ],
              if (finished && failure == null && a.result != null) ...[
                SettingsGroup(
                  children: [
                    for (final (key, label)
                        in widget.restoring
                            ? [
                                ('added', '新增记录'),
                                ('restoredFiles', '恢复原文件'),
                                ('duplicates', '重复跳过'),
                                ('conflicts', '冲突保留本机'),
                                ('restoredPreferences', '偏好已恢复'),
                                ('preferenceFailures', '偏好未恢复'),
                              ]
                            : [
                                ('name', '文件'),
                                ('count', '记录'),
                                ('bytes', '大小'),
                              ])
                      if (a.result![key] != null)
                        SettingsField(
                          label,
                          key == 'bytes'
                              ? backupBytes(a.result![key] as int)
                              : '${a.result![key]}',
                        ),
                  ],
                ),
                for (final value in (a.result!['omissions'] as List? ?? []))
                  _BackupNote(value.toString()),
                for (final value in (a.result!['warnings'] as List? ?? []))
                  _BackupNote(value.toString()),
              ],
              FButton(
                variant: finished
                    ? FButtonVariant.primary
                    : FButtonVariant.outline,
                onPress: finished
                    ? () => Navigator.pop(context)
                    : a.message == '正在合并本机记录'
                    ? null
                    : stop,
                child: Text(finished ? '完成' : '取消任务'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
