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

import '../forum/saved_images_repository.dart';
import '../local_media/local_media_repository.dart';
import '../profile/profile_repository.dart';
import '../profile/profile_widgets.dart';
import '../profile/settings_components.dart';
import 'backup_models.dart';
import 'backup_repository.dart';
part 'backup_management.dart';
part 'backup_restore.dart';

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

enum _BackupView {
  home('备份与恢复'),
  plans('备份'),
  restore('恢复');

  const _BackupView(this.title);
  final String title;
}

class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key}) : _view = _BackupView.home;
  const BackupPage._(this._view);
  final _BackupView _view;
  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  late final repository = ref.read(backupRepositoryProvider);
  List<BackupFile> outputs = [];
  int? temporary;
  int temporaryRequest = 0;
  Map<String, BackupBundle> pending = {};
  bool loading = true;
  String? error;
  late final AppLifecycleListener lifecycle;
  int generation = 0;
  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> refreshFiles() async {
    if (loading ||
        widget._view == _BackupView.plans ||
        repository.busy ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final request = ++generation;
    final files = await repository.files();
    if (mounted && request == generation) setState(() => outputs = files);
  }

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: () => unawaited(refreshFiles()));
    unawaited(load());
  }

  Future<void> readTemporary() async {
    final request = ++temporaryRequest;
    temporary = null;
    if (repository.busy) return;
    try {
      final value = await repository.temporaryBytes();
      if (mounted && request == temporaryRequest) {
        setState(() => temporary = value);
      }
    } on Object {
      // A busy workspace cannot invalidate the existing backup list.
    }
  }

  Future<void> load({bool localChanges = false}) async {
    final request = ++generation;
    try {
      switch (widget._view) {
        case _BackupView.home:
          await repository.initializeForeground();
          if (!mounted || request != generation) return;
          unawaited(readTemporary());
          final files = await repository.files(
            previous: localChanges ? outputs : null,
          );
          if (!mounted || request != generation) return;
          outputs = files;
        case _BackupView.plans:
          await repository.load();
        case _BackupView.restore:
          outputs = await repository.files();
          pending = await repository.pendingMedia();
      }
      error = null;
    } catch (_) {
      error = widget._view == _BackupView.plans ? '备份方案读取失败' : '备份文件读取失败';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> edit([BackupPlan? plan]) async {
    await _backupRoute(
      context,
      BackupPlanEditor(
        plan:
            plan ??
            BackupPlan(
              id: backupId(),
              name: '',
              owners: const ['device'],
              allOwners: true,
              includeVideos: false,
              modules: const ['saved_images'],
            ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> open(Widget page) async {
    await _backupRoute<void>(context, page);
    if (mounted) {
      await load(
        localChanges: page is BackupPage && page._view == _BackupView.plans,
      );
    }
  }

  Future<void> clearTemporary() async {
    if (!await confirm(
      context,
      '清理临时文件？',
      '只清理中断任务留下的副本，预计释放 ${backupBytes(temporary!)}。备份和原文件会保留。',
      action: '清理',
    )) {
      return;
    }
    try {
      await repository.temporaryBytes(clean: true);
      if (mounted) {
        setState(() => temporary = null);
        await readTemporary();
      }
    } catch (_) {
      if (mounted) inform(context, '清理未完成');
    }
  }

  Future<void> import([BackupFile? file]) async {
    await _importBackup(context, repository, file);
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: repository,
    builder: (context, _) => PageFrame(
      title: widget._view.title,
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
              children: switch (widget._view) {
                _BackupView.home => overview(),
                _BackupView.plans => plans(),
                _BackupView.restore => restore(),
              },
            ),
    ),
  );

  List<Widget> overview() {
    final files = outputs.where((f) => f.available);
    final unavailable = outputs.length - files.length;
    final latest = files.firstOrNull;
    final canClean = (temporary ?? 0) > 0 && !repository.busy;
    return [
      SettingsGroup(
        children: [
          SettingsRow(
            icon: FLucideIcons.archive,
            title: '备份',
            subtitle: latest == null ? null : '上次备份于 ${latest.date}',
            onTap: () => open(const BackupPage._(_BackupView.plans)),
          ),
          SettingsRow(
            icon: FLucideIcons.archiveRestore,
            title: '恢复',
            subtitle: '从本机或其他文件恢复',
            onTap: () => open(const BackupPage._(_BackupView.restore)),
          ),
        ],
      ),
      SettingsGroup(
        title: '存储管理',
        children: [
          SettingsRow(
            icon: FLucideIcons.files,
            title: '备份文件',
            value: backupBytes(files.fold<int>(0, (sum, f) => sum + f.bytes)),
            subtitle: unavailable > 0 ? '$unavailable 份待处理' : null,
            onTap: () => open(_FileBrowser(repository, null)),
          ),
          SettingsRow(
            icon: FLucideIcons.fileClock,
            title: '临时文件',
            value: temporary == null ? '—' : backupBytes(temporary!),
            trailing: canClean ? null : const SizedBox(width: 15),
            onTap: canClean ? clearTemporary : null,
          ),
        ],
      ),
    ];
  }

  List<Widget> plans() => [
    SettingsGroup(
      children: [
        SettingsRow(
          icon: FLucideIcons.circlePlus,
          title: '新建备份方案',
          onTap: repository.busy ? null : edit,
        ),
      ],
    ),
    if (repository.plans.isNotEmpty)
      SettingsGroup(
        title: '备份方案',
        children: [
          for (final p in repository.plans)
            SettingsRow(
              icon: p.automatic
                  ? FLucideIcons.calendarClock
                  : FLucideIcons.archive,
              title: p.name,
              subtitle:
                  '${p.update ? '更新已有备份' : '每次新建备份'}${p.status == null ? '' : ' · ${p.status}'}',
              value: backupSchedule(p),
              onTap: repository.busy ? null : () => edit(p),
            ),
        ],
      ),
  ];

  List<Widget> restore() => [
    const _ImportedPendingEntry(),
    SettingsGroup(
      children: [
        SettingsRow(
          title: '从其他位置选择文件',
          icon: FLucideIcons.folderOpen,
          value: '.jnext',
          onTap: repository.busy ? null : () => import(),
        ),
      ],
    ),
    if (outputs.any((f) => f.available))
      SettingsGroup(
        title: '本机备份',
        children: [
          for (final file in outputs.where((f) => f.available))
            _fileRow(file, repository.busy ? null : () => import(file)),
        ],
      ),
    if (pending.isNotEmpty)
      SettingsGroup(
        children: [
          for (final bundle in pending.values)
            SettingsRow(
              title: '继续关联原文件',
              icon: FLucideIcons.link,
              value: '${assetsOf(bundle).length} 条',
              onTap: () async {
                try {
                  final links = await repository.resolveMedia(bundle);
                  if (!mounted) return;
                  final result = await _backupRoute<MediaLinks>(
                    context,
                    _LinkMedia(bundle, links),
                  );
                  if (result != null && result.matched.isNotEmpty) {
                    await repository.linkPending(bundle, result);
                    if (!mounted) return;
                    ref.invalidate(localMediaProvider);
                    await load();
                  }
                } catch (_) {
                  if (mounted) {
                    inform(context, '关联未完成，请刷新后重试');
                  }
                }
              },
            ),
        ],
      ),
  ];
}

class BackupPlanEditor extends ConsumerStatefulWidget {
  const BackupPlanEditor({super.key, required this.plan});
  final BackupPlan plan;
  @override
  ConsumerState<BackupPlanEditor> createState() => _BackupPlanEditorState();
}

class _BackupPlanEditorState extends ConsumerState<BackupPlanEditor> {
  late BackupPlan plan = widget.plan.change({
    'modules': widget.plan.modules
        .map(categoryOf)
        .where(backupChoices.containsKey)
        .toSet()
        .toList(),
  });
  late final name = TextEditingController(text: plan.name);
  late final repository = ref.read(backupRepositoryProvider);
  bool saving = false;
  bool get valid =>
      name.text.trim().isNotEmpty &&
      plan.folder.isNotEmpty &&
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
      if (!plan.allOwners &&
          !await confirm(
            context,
            '更新旧版备份方案？',
            '此后将包含本机、访客和所有账号的所选内容。站内收藏与待核对记录不再导出。',
            action: '更新方案',
          )) {
        return false;
      }
      plan = plan.change({
        'name': name.text.trim(),
        'allOwners': true,
        'owners': ['device'],
      });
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
    if (saving) return;
    setState(() => saving = true);
    try {
      final estimate = await repository.estimate(plan);
      final bytes = estimate.bytes(plan);
      final free = (await repository.platform.workspace())['freeBytes'] as int;
      final old = plan.update && plan.files.isNotEmpty
          ? plan.files.last['bytes'] as int
          : 0;
      if (!mounted) return;
      if (await _backupRoute<bool>(
                context,
                _ConfirmExport(
                  plan.change({'name': name.text.trim()}),
                  bytes,
                  old,
                  free,
                ),
              ) !=
              true ||
          !mounted) {
        return;
      }
    } catch (_) {
      if (mounted) inform(context, '无法读取备份内容，请检查目录');
      return;
    } finally {
      if (mounted) setState(() => saving = false);
    }
    if (!mounted || !await save(close: false) || !mounted) return;
    await execute(false);
  }

  Future<void> execute(bool skip) async {
    try {
      final task = repository.export(plan, skipMissing: skip);
      await _backupRoute<void>(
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

  Future<void> modules() async {
    try {
      final estimate = await repository.estimate(plan);
      if (!mounted) return;
      final result = await _backupRoute<BackupPlan>(
        context,
        _ContentPicker(plan, estimate),
      );
      if (mounted && result != null) setState(() => plan = result);
    } catch (_) {
      if (mounted) inform(context, '无法读取本机内容');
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
              title: '备份内容',
              icon: FLucideIcons.files,
              value: '${plan.modules.length} 项',
              subtitle: plan.modules.contains('local_media')
                  ? _mediaSummary(plan)
                  : plan.modules.map((e) => backupChoices[e]).join('、'),
              onTap: saving ? null : modules,
            ),
            if (plan.modules.contains('local_media') && plan.includeVideos)
              SettingsRow(
                title: '视频选择',
                icon: FLucideIcons.video,
                value: plan.selectedVideos.isEmpty
                    ? '全部已登记视频'
                    : '${plan.selectedVideos.length} 个',
                onTap: saving ? null : videos,
              ),
            SettingsRow(
              title: '目标目录',
              subtitle: plan.folderName.isEmpty ? '选择目录' : plan.folderName,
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
              icon: FLucideIcons.timer,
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
                icon: FLucideIcons.calendarClock,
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
          const _BackupNote('更新图片收藏会移除已取消的图片。新建备份可保留不同时间的版本。'),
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
        ...[
          FButton(
            onPress: saving || repository.busy || !valid ? null : run,
            child: const Text('立即备份'),
          ),
          const SizedBox(height: 12),
        ],
        FButton(
          variant: FButtonVariant.outline,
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
                      try {
                        final files = (await repository.files())
                            .where((f) => f.plan.id == plan.id && f.available)
                            .toList();
                        if (!context.mounted) return;
                        final remove = await _backupRoute<bool>(
                          context,
                          _DeletePlan(plan, files),
                        );
                        if (remove == null) return;
                        await repository.removePlan(plan);
                        if (remove) {
                          for (final f in files) {
                            await repository.deleteFile(f);
                          }
                        }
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
              icon: FLucideIcons.clock,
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
              icon: FLucideIcons.batteryCharging,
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
          icon: FLucideIcons.listChecks,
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
            icon: FLucideIcons.fileText,
            onTap: () => context.push('/post/$post'),
          ),
        if (uid != null && RegExp(r'^\d+$').hasMatch(uid))
          SettingsRow(
            title: '打开对话核对',
            icon: FLucideIcons.messageCircle,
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
                                (
                                  'conflicts',
                                  a.result!['preferBackup'] == true
                                      ? '冲突采用备份'
                                      : '冲突保留本机',
                                ),
                                if ((a.result!['repaired'] ?? 0) > 0)
                                  ('repaired', '修复或替换原图'),
                                if ((a.result!['unlinked'] ?? 0) > 0)
                                  ('unlinked', '待关联媒体'),
                                ('restoredPreferences', '偏好已恢复'),
                                ('preferenceFailures', '偏好未恢复'),
                              ]
                            : [
                                ('name', '文件'),
                                ('folderName', '保存位置'),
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
                if (!widget.restoring && a.result!['file'] != null)
                  TextButton(
                    onPressed: () async {
                      final files = await widget.repository.files();
                      if (!context.mounted) return;
                      final file = files
                          .where(
                            (f) => f.token == a.result!['file'] && f.available,
                          )
                          .firstOrNull;
                      await _backupRoute<void>(
                        context,
                        _FileBrowser(widget.repository, file),
                      );
                      if (!context.mounted) return;
                      Navigator.pop(context);
                    },
                    child: const Text('查看备份文件'),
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

Future<void> _importBackup(
  BuildContext context,
  BackupRepository repository,
  BackupFile? file,
) async {
  try {
    final future = repository.inspect(plan: file?.plan, token: file?.token);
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
    if (bundle == null || !context.mounted) return;
    try {
      await _backupRoute(context, BackupRestorePage(bundle: bundle));
    } finally {
      await repository.discard(bundle);
    }
  } catch (e) {
    if (context.mounted) {
      inform(context, e is BackupFailure ? e.message : '备份读取未完成');
    }
  }
}
