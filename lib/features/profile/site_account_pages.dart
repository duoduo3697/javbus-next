import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../auth/auth_repository.dart';
import '../auth/captcha_field.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'settings_components.dart';
import 'site_account.dart';
import 'site_profile_provider.dart';

export 'site_profile_provider.dart' show siteProfileProvider;
export 'site_account_overview.dart' show SiteAccountOverview;

enum SecurityTask {
  password('修改密码', FLucideIcons.lock, {'newpassword', 'newpassword2'}),
  question('安全提问', FLucideIcons.circleHelp, {'questionidnew', 'answernew'}),
  email('修改邮箱', FLucideIcons.mail, {'emailnew'});

  const SecurityTask(this.title, this.icon, this.names);
  final String title;
  final IconData icon;
  final Set<String> names;

  bool available(SiteForm form) =>
      form.kind == 'security' &&
      form.fields.map((f) => f.name).toSet().containsAll({
        'oldpassword',
        ...names,
      });
  bool includes(SiteField field) =>
      field.name == 'oldpassword' || names.contains(field.name);
}

class SecurityMenu extends StatelessWidget {
  const SecurityMenu({super.key, required this.form, required this.onSaved});
  final VoidCallback onSaved;
  final SiteForm form;
  @override
  Widget build(BuildContext context) {
    final email =
        form.fields.where((f) => f.name == 'emailnew').firstOrNull?.value ?? '';
    final at = email.lastIndexOf('@');
    SettingsRow row(SecurityTask task) => SettingsRow(
      title: task.title,
      icon: task.icon,
      value: task == SecurityTask.email && at > 0
          ? '${email.characters.first}•••${email.substring(at)}'
          : null,
      onTap: () async {
        final saved = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => SiteFormPage(kind: 'security', task: task),
          ),
        );
        if (context.mounted && saved == true) onSaved();
      },
    );
    final login = [
      for (final task in [SecurityTask.password, SecurityTask.question])
        if (task.available(form)) row(task),
    ];
    return SettingsBody(
      children: [
        if (login.isNotEmpty) SettingsGroup(title: '登录验证', children: login),
        if (SecurityTask.email.available(form))
          SettingsGroup(title: '账号邮箱', children: [row(SecurityTask.email)])
        else if (login.isEmpty)
          const StatusView(message: '网站暂未提供可修改的安全选项'),
      ],
    );
  }
}

class SiteFormPage extends ConsumerStatefulWidget {
  const SiteFormPage({super.key, required this.kind, this.task});
  final SecurityTask? task;
  bool get menu => kind == 'security' && task == null;
  final String kind;
  @override
  ConsumerState<SiteFormPage> createState() => _SiteFormPageState();
}

class _SiteFormPageState extends ConsumerState<SiteFormPage>
    with FormCaptcha<SiteFormPage> {
  SiteForm? form;
  Object? error;
  bool loading = true, saving = false, uncertain = false;
  String? status;
  final inputs = <String, TextEditingController>{};

  String group = 'base';
  String get title => switch (widget.kind) {
    'profile' => '编辑资料',
    'security' => widget.task?.title ?? '账号安全',
    'privacy' => '隐私设置',
    'avatar' => '修改头像',
    _ => '账号设置',
  };
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({SiteForm? verified}) async {
    setState(() {
      loading = true;
      error = null;
      status = null;
    });
    try {
      final repo = ref.read(siteAccountProvider)!;
      final value = verified ?? await repo.form(widget.kind, group: group);

      if (!mounted) return;
      if (widget.task?.available(value) == false) {
        throw const CatalogFailure('该选项已不可用，请返回重新查看');
      }
      for (final c in inputs.values) {
        c.clear();
        c.dispose();
      }
      inputs.clear();
      for (final f in value.fields) {
        if (widget.menu || widget.task?.includes(f) == false) continue;
        inputs[f.name] = TextEditingController(text: f.value);
      }
      setState(() {
        form = value;
        code.clear();
        codeFailed = false;
        captcha = null;
        uncertain = false;
      });
      if (!widget.menu && value.captchaScript != null) {
        setState(() => loading = false);
        await changeCode(() => repo.captcha(value));
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> save() async {
    final f = form;
    if (f == null || saving || codeBlocked || uncertain) return;
    if (widget.menu) return;
    if (widget.task == SecurityTask.password &&
        inputs['newpassword']!.text.isEmpty) {
      setState(() => status = '请填写新密码');
      return;
    }
    if (widget.task == SecurityTask.email &&
        inputs['emailnew']!.text.trim().isEmpty) {
      setState(() => status = '请填写新邮箱');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      final verified = await ref.read(siteAccountProvider)!.submit(f, {
        for (final e in inputs.entries) e.key: e.value.text,
      }, captcha: code.text);
      if (!mounted) return;
      inform(context, '已保存到网站', kind: AppFeedbackKind.success);
      if (widget.kind == 'security') {
        for (final c in inputs.values) {
          c.clear();
        }
        try {
          await ref.read(authRepositoryProvider)!.verify();
        } catch (_) {
          if (mounted) inform(context, '网站已确认保存，请重新验证登录状态');
        }
      }
      if (!mounted) return;
      final uid =
          ref.read(profileProvider).asData?.value.data['uid'] as String?;
      if (uid != null) ref.invalidate(siteProfileProvider(uid));
      if (widget.task != null) {
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      await load(verified: verified);
    } catch (e) {
      if (mounted) {
        setState(() {
          status = e is CatalogFailure ? e.message : '保存失败，请重试';
          uncertain = e is SiteMutationFailure && e.uncertain;
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    for (final c in inputs.values) {
      c.clear();
      c.dispose();
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: title,
    child: AccountRequired(
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: StatusView(
                message: error is CatalogFailure
                    ? (error as CatalogFailure).message
                    : '表单读取失败',
                action: '重试',
                onAction: load,
              ),
            )
          : widget.menu
          ? SecurityMenu(form: form!, onSaved: load)
          : SettingsBody(
              children: [
                if (widget.kind == 'profile')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: AppSelectField<String>(
                      value: group,
                      decoration: const InputDecoration(labelText: '资料分组'),
                      options: const [
                        ('base', '基本资料'),
                        ('contact', '联系方式'),
                        ('edu', '教育情况'),
                        ('work', '工作情况'),
                        ('info', '个人信息'),
                      ],
                      onChanged: saving
                          ? null
                          : (v) async {
                              if (v == null || v == group) return;
                              if (form!.fields.any(
                                    (f) => inputs[f.name]!.text != f.value,
                                  ) &&
                                  !await confirm(
                                    context,
                                    '切换资料分组？',
                                    '尚未保存的编辑会丢弃。',
                                  )) {
                                return;
                              }
                              group = v;
                              await load();
                            },
                    ),
                  ),
                if (widget.kind == 'profile')
                  TextButton.icon(
                    onPressed: () => context.push('/me/avatar'),
                    icon: const Icon(FLucideIcons.image),
                    label: const Text('修改头像'),
                  ),
                for (final f in form!.fields.where(
                  (f) => inputs.containsKey(f.name),
                ))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: f.type == 'select'
                        ? AppSelectField<String>(
                            key: ValueKey(
                              '${f.name}:${inputs[f.name]!.text}:${f.options.length}',
                            ),
                            value: f.options.containsKey(inputs[f.name]!.text)
                                ? inputs[f.name]!.text
                                : null,
                            decoration: InputDecoration(labelText: f.label),
                            options: [
                              for (final e in f.options.entries)
                                (e.key, e.value),
                            ],
                            onChanged: saving
                                ? null
                                : (v) async {
                                    final previous = inputs[f.name]!.text;
                                    inputs[f.name]!.text = v ?? '';
                                    if (f.district == null) {
                                      setState(() {});
                                      return;
                                    }
                                    setState(() => saving = true);
                                    try {
                                      final fields = await ref
                                          .read(siteAccountProvider)!
                                          .district(form!, f, {
                                            for (final e in inputs.entries)
                                              e.key: e.value.text,
                                          });
                                      if (!mounted) return;
                                      final names = f.district!.names,
                                          index = form!.fields.indexWhere(
                                            (e) => names.contains(e.name),
                                          );
                                      form!.fields.removeWhere(
                                        (e) => names.contains(e.name),
                                      );
                                      form!.fields.insertAll(index, fields);
                                      for (final name in names) {
                                        inputs.remove(name)?.dispose();
                                      }
                                      for (final field in fields) {
                                        inputs[field.name] =
                                            TextEditingController(
                                              text: field.value,
                                            );
                                      }
                                    } catch (e) {
                                      inputs[f.name]?.text = previous;
                                      if (mounted) {
                                        setState(
                                          () => status = e is CatalogFailure
                                              ? e.message
                                              : '地区读取失败，请重新读取表单',
                                        );
                                      }
                                    } finally {
                                      if (mounted) {
                                        setState(() => saving = false);
                                      }
                                    }
                                  },
                          )
                        : f.type == 'checkbox'
                        ? CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(f.label),
                            value: inputs[f.name]!.text.isNotEmpty,
                            onChanged: saving
                                ? null
                                : (v) => setState(
                                    () => inputs[f.name]!.text = v == true
                                        ? f.value.isEmpty
                                              ? '1'
                                              : f.value
                                        : '',
                                  ),
                          )
                        : TextFormField(
                            controller: inputs[f.name],
                            readOnly: saving,
                            obscureText: f.secret,
                            autocorrect: !f.secret,
                            enableSuggestions: !f.secret,
                            maxLines: f.type == 'textarea' ? 5 : 1,
                            decoration: InputDecoration(
                              labelText: f.name == 'emailnew' ? '新邮箱' : f.label,
                            ),
                            keyboardType: f.name.contains('email')
                                ? TextInputType.emailAddress
                                : null,
                          ),
                  ),
                if (form!.captchaScript != null) ...[
                  codeField(
                    saving || uncertain || form!.used,
                    () => ref.read(siteAccountProvider)!.captcha(form!),
                  ),
                  if (status == null) const SizedBox(height: 18),
                ],
                if (status != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(status!),
                  ),
                if (form?.used == true || uncertain)
                  OutlinedButton(
                    onPressed: saving
                        ? null
                        : () async {
                            if (uncertain &&
                                !await confirm(
                                  context,
                                  '重新读取表单？',
                                  '请先核对网站是否已保存。本次只重新读取，不重复提交。',
                                )) {
                              return;
                            }
                            await load();
                          },
                    child: const Text('重新读取表单'),
                  )
                else
                  FButton(
                    onPress: saving || codeBlocked ? null : save,
                    child: Text(saving ? '正在保存…' : '保存'),
                  ),
              ],
            ),
    ),
  );
}

class SiteRecordsPage extends ConsumerStatefulWidget {
  const SiteRecordsPage({super.key, required this.permissions});
  final bool permissions;
  @override
  ConsumerState<SiteRecordsPage> createState() => _SiteRecordsPageState();
}

class _SiteRecordsPageState extends ConsumerState<SiteRecordsPage> {
  String kind = 'records';
  SiteTable? data;
  Object? error;
  bool busy = true;
  @override
  void initState() {
    super.initState();
    kind = widget.permissions ? 'permissions' : 'records';
    load();
  }

  Future<void> load({bool more = false}) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final p = await ref
          .read(siteAccountProvider)!
          .credits(kind, next: more ? data?.next : null);
      if (mounted) {
        setState(
          () => data = more
              ? SiteTable(p.headers, [...data!.rows, ...p.rows], next: p.next)
              : p,
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: widget.permissions ? '等级与权限' : '积分记录与规则',
    child: AccountRequired(
      child: Column(
        children: [
          if (!widget.permissions)
            Padding(
              padding: const EdgeInsets.all(16),
              child: AppSelectField<String>(
                value: kind,
                decoration: const InputDecoration(labelText: '查看'),
                options: const [
                  ('records', '积分记录'),
                  ('rewards', '系统奖励记录'),
                  ('rules', '积分规则'),
                ],
                onChanged: busy
                    ? null
                    : (v) {
                        kind = v!;
                        load();
                      },
              ),
            ),
          Expanded(
            child: PullRefresh(
              onRefresh: () => load(),
              child: SettingsBody(
                children: [
                  if (data != null)
                    for (final row in data!.rows)
                      SettingsGroup(
                        title: row.isEmpty ? '记录' : row.first,
                        children: [
                          for (var i = 1; i < row.length; i++)
                            SettingsField(
                              i < data!.headers.length
                                  ? data!.headers[i]
                                  : '详情',
                              row[i],
                            ),
                        ],
                      ),
                  if (data?.rows.isEmpty == true)
                    const StatusView(message: '暂无记录'),
                  if (busy) const Center(child: ListProgress()),
                  if (error != null)
                    StatusView(
                      message: error is CatalogFailure
                          ? (error as CatalogFailure).message
                          : '读取失败',
                      action: '重试',
                      onAction: () => load(),
                    ),
                  if (data?.next != null && !busy)
                    TextButton(
                      onPressed: () => load(more: true),
                      child: const Text('加载更多'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
