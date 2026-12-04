import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import '../forum/forum_images.dart';
import '../auth/auth_repository.dart';
import 'site_account.dart';
import 'site_daily_check.dart';
import 'site_profile_provider.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';

export 'site_profile_provider.dart' show siteProfileProvider;

class SiteAccountOverview extends ConsumerWidget {
  const SiteAccountOverview({super.key, required this.uid});
  final String uid;
  @override
  Widget build(BuildContext context, WidgetRef ref) => PageFrame(
    title: '账号详情',
    child: ref
        .watch(siteProfileProvider(uid))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: StatusView(
              message: e is CatalogFailure ? e.message : '资料读取失败',
              action: '重试',
              onAction: () => ref.invalidate(siteProfileProvider(uid)),
            ),
          ),
          data: (p) => RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(siteProfileProvider(uid));
              await ref.read(siteProfileProvider(uid).future);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(24),
              children: [
                Row(
                  children: [
                    if (p.avatar != null)
                      ForumAvatar(
                        url: p.avatar,
                        referer:
                            'https://www.javbus.com/forum/home.php?mod=space&uid=$uid&do=profile',
                        name: p.name,
                        size: 64,
                      )
                    else
                      PersonAvatar(name: p.name, size: 64),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        p.name,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                SectionCard(
                  title: '基本资料',
                  children: [
                    for (final e in p.fields.entries.where(
                      (e) =>
                          !RegExp(r'積分|积分|里程|金錢|金钱|等級|等级|用戶組|用户组|權限|权限')
                              .hasMatch(e.key),
                    ))
                      InfoRow(e.key, e.value),
                    ListTile(
                      title: const Text('编辑资料'),
                      trailing: const Icon(FLucideIcons.chevronRight),
                      onTap: () => context.push('/me/edit'),
                    ),
                  ],
                ),
                SectionCard(
                  title: '积分与签到',
                  children: [
                    for (final e in p.fields.entries.where(
                      (e) => RegExp(r'積分|积分|里程|金錢|金钱').hasMatch(e.key),
                    ))
                      InfoRow(e.key, e.value),
                    InfoRow(
                      '登录奖励',
                      ref.watch(siteDailyCheckProvider) ?? '等待首次前台核对',
                    ),
                    ListTile(
                      title: const Text('积分记录与规则'),
                      trailing: const Icon(FLucideIcons.chevronRight),
                      onTap: () => context.push('/me/credits'),
                    ),
                  ],
                ),
                SectionCard(
                  title: '等级与权限',
                  children: [
                    for (final e in p.fields.entries.where(
                      (e) => RegExp(r'等級|等级|用戶組|用户组|權限|权限').hasMatch(e.key),
                    ))
                      InfoRow(e.key, e.value),
                    ListTile(
                      title: const Text('查看完整权限'),
                      trailing: const Icon(FLucideIcons.chevronRight),
                      onTap: () => context.push('/me/permissions'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
  );
}

class SiteFormPage extends ConsumerStatefulWidget {
  const SiteFormPage({super.key, required this.kind});
  final String kind;
  @override
  ConsumerState<SiteFormPage> createState() => _SiteFormPageState();
}

class _SiteFormPageState extends ConsumerState<SiteFormPage> {
  SiteForm? form;
  Object? error;
  bool loading = true, saving = false, uncertain = false;
  String? status;
  final inputs = <String, TextEditingController>{};
  Uint8List? captcha;
  final code = TextEditingController();
  String group = 'base';
  String get title => switch (widget.kind) {
    'profile' => '编辑资料',
    'security' => '账号安全',
    'privacy' => '隐私设置',
    'avatar' => '修改头像',
    _ => '账号设置',
  };
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
      status = null;
    });
    try {
      final repo = ref.read(siteAccountProvider)!;
      final value = await repo.form(widget.kind, group: group);
      final image = await repo.captcha(value);
      if (!mounted) return;
      for (final c in inputs.values) {
        c.clear();
        c.dispose();
      }
      inputs.clear();
      for (final f in value.fields) {
        inputs[f.name] = TextEditingController(text: f.value);
      }
      setState(() {
        form = value;
        captcha = image;
        uncertain = false;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> save() async {
    final f = form;
    if (f == null || saving || uncertain) return;
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      await ref.read(siteAccountProvider)!.submit(f, {
        for (final e in inputs.entries) e.key: e.value.text,
      }, captcha: code.text);
      if (!mounted) return;
      inform(context, '已保存到网站');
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
      final uid =
          ref.read(profileProvider).asData?.value.data['uid'] as String?;
      if (uid != null) ref.invalidate(siteProfileProvider(uid));
      await load();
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
    code.clear();
    code.dispose();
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
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (widget.kind == 'profile')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: DropdownButtonFormField<String>(
                      initialValue: group,
                      decoration: const InputDecoration(labelText: '资料分组'),
                      items: const [
                        DropdownMenuItem(value: 'base', child: Text('基本资料')),
                        DropdownMenuItem(value: 'contact', child: Text('联系方式')),
                        DropdownMenuItem(value: 'edu', child: Text('教育情况')),
                        DropdownMenuItem(value: 'work', child: Text('工作情况')),
                        DropdownMenuItem(value: 'info', child: Text('个人信息')),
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
                for (final f in form?.fields ?? <SiteField>[])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: f.type == 'select'
                        ? DropdownButtonFormField<String>(
                            key: ValueKey(
                              '${f.name}:${inputs[f.name]!.text}:${f.options.length}',
                            ),
                            initialValue:
                                f.options.containsKey(inputs[f.name]!.text)
                                ? inputs[f.name]!.text
                                : null,
                            isExpanded: true,
                            decoration: InputDecoration(labelText: f.label),
                            items: f.options.entries
                                .map(
                                  (e) => DropdownMenuItem(
                                    value: e.key,
                                    child: Text(
                                      e.value,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: saving
                                ? null
                                : (v) async {
                                    final previous = inputs[f.name]!.text;
                                    inputs[f.name]!.text = v ?? '';
                                    if (f.district == null) return;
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
                            decoration: InputDecoration(labelText: f.label),
                            keyboardType: f.name.contains('email')
                                ? TextInputType.emailAddress
                                : null,
                          ),
                  ),
                if (captcha != null) ...[
                  Image.memory(captcha!, height: 64),
                  TextField(
                    controller: code,
                    decoration: const InputDecoration(labelText: '验证码'),
                  ),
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
                    onPress: saving ? null : save,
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
              child: DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: const InputDecoration(labelText: '查看'),
                items: const [
                  DropdownMenuItem(value: 'records', child: Text('积分记录')),
                  DropdownMenuItem(value: 'rewards', child: Text('系统奖励记录')),
                  DropdownMenuItem(value: 'rules', child: Text('积分规则')),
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
            child: RefreshIndicator(
              onRefresh: () => load(),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(24),
                children: [
                  if (data != null)
                    for (final row in data!.rows)
                      SectionCard(
                        title: row.isEmpty ? '记录' : row.first,
                        children: [
                          for (var i = 1; i < row.length; i++)
                            InfoRow(
                              i < data!.headers.length
                                  ? data!.headers[i]
                                  : '详情',
                              row[i],
                            ),
                        ],
                      ),
                  if (data?.rows.isEmpty == true)
                    const StatusView(message: '暂无记录'),
                  if (busy) const Center(child: CircularProgressIndicator()),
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
