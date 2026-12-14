import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import '../profile/profile_widgets.dart';
import '../auth/login_decoration.dart';
import 'javdb_models.dart';
import 'supplement_state.dart';

class SupplementPage extends ConsumerStatefulWidget {
  const SupplementPage({super.key});
  @override
  ConsumerState<SupplementPage> createState() => _SupplementPageState();
}

class _SupplementPageState extends ConsumerState<SupplementPage> {
  final username = TextEditingController(),
      password = TextEditingController(),
      answer = TextEditingController();
  final form = GlobalKey<FormState>();
  JavdbCaptcha? challenge;
  bool loading = false, submitting = false, obscure = true, imageFailed = false;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final session = ref.read(supplementSessionProvider);
      if (mounted &&
          session != null &&
          !session.available &&
          !session.restoring) {
        load();
      }
    });
  }

  Future<void> load() async {
    if (loading || submitting) return;
    setState(() {
      loading = true;
      challenge = null;
      imageFailed = false;
    });
    answer.clear();
    try {
      final next = await ref.read(supplementSessionProvider)!.captcha();
      if (mounted) setState(() => challenge = next);
    } on Object {
      if (mounted) setState(() => imageFailed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> login() async {
    if (challenge == null ||
        submitting ||
        loading ||
        !form.currentState!.validate()) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      submitting = true;
      error = null;
    });
    try {
      await ref
          .read(supplementSessionProvider)!
          .login(
            username: username.text.trim(),
            password: password.text,
            challenge: challenge!,
            answer: answer.text.trim(),
          );
      password.clear();
      answer.clear();
      challenge = null;
    } on Object {
      if (mounted) setState(() => error = '登录未完成，请核对账号、密码和验证码后重试');
    } finally {
      if (mounted) {
        setState(() => submitting = false);
        if (!ref.read(supplementSessionProvider)!.available) await load();
      }
    }
  }

  @override
  void dispose() {
    for (final c in [username, password, answer]) {
      c.clear();
      c.dispose();
    }
    super.dispose();
  }

  InputDecoration decoration(String label, {Widget? suffix}) =>
      loginDecoration(context, '请输入$label', suffix: suffix).copyWith(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
      );

  @override
  Widget build(BuildContext context) {
    ref.watch(supplementStatusProvider);
    final session = ref.watch(supplementSessionProvider);
    final colors = context.theme.colors;
    if (session == null) {
      return const PageFrame(
        title: '补充资源',
        child: Center(child: StatusView(message: '当前功能暂不可用')),
      );
    }
    return PopScope(
      canPop: !submitting,
      child: PageFrame(
        title: '补充资源',
        maxWidth: 560,
        child: AutofillGroup(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              if (session.available) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    FLucideIcons.circleCheck,
                    color: colors.primary,
                  ),
                  title: const Text('已登录'),
                  subtitle: Text(session.name ?? '已登录账号'),
                ),
                const SizedBox(height: 12),
                const Text('资源状态：可用'),
                const SizedBox(height: 10),
                Text(
                  '资源由 JavDB 提供',
                  style: TextStyle(fontSize: 12, color: colors.mutedForeground),
                ),
                const SizedBox(height: 28),
                FButton(
                  onPress: () => context.go('/'),
                  child: const Text('返回片源库'),
                ),
                const SizedBox(height: 16),
                FButton(
                  variant: .outline,
                  onPress: submitting
                      ? null
                      : () async {
                          if (!await confirm(
                                context,
                                '退出补充资源？',
                                '收起扩展浏览入口，保留原账号、收藏与浏览记录。',
                                action: '退出',
                              ) ||
                              !mounted) {
                            return;
                          }
                          setState(() => submitting = true);
                          try {
                            await session.logout();
                          } catch (_) {
                            if (context.mounted) {
                              inform(context, '退出状态未能保存，请重试');
                            }
                          } finally {
                            if (mounted) {
                              setState(() => submitting = false);
                              await load();
                            }
                          }
                        },
                  child: const Text('退出补充资源'),
                ),
              ] else ...[
                Text(
                  '登录后可浏览和搜索更多影片资源。',
                  style: TextStyle(color: colors.mutedForeground),
                ),
                const SizedBox(height: 8),
                Text(
                  '资源由 JavDB 提供，使用对应账号登录。',
                  style: TextStyle(fontSize: 12, color: colors.mutedForeground),
                ),
                if (session.status case final status?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      status,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                if (session.restoring)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                if (session.canRestore && !session.restoring)
                  TextButton(
                    onPressed: () async {
                      try {
                        await session.verify();
                      } catch (_) {
                        if (context.mounted) inform(context, '暂时无法确认登录状态，请重试');
                      }
                      if (mounted && !session.available && challenge == null) {
                        await load();
                      }
                    },
                    child: const Text('重新检查登录状态'),
                  ),
                const SizedBox(height: 24),
                Form(
                  key: form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: username,
                        enabled: !submitting,
                        autofillHints: const [AutofillHints.username],
                        textInputAction: TextInputAction.next,
                        decoration: decoration('账号'),
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? '请输入账号' : null,
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: password,
                        enabled: !submitting,
                        obscureText: obscure,
                        autofillHints: const [AutofillHints.password],
                        enableSuggestions: false,
                        autocorrect: false,
                        textInputAction: TextInputAction.next,
                        decoration: decoration(
                          '密码',
                          suffix: IconButton(
                            tooltip: obscure ? '显示密码' : '隐藏密码',
                            onPressed: () => setState(() => obscure = !obscure),
                            icon: Icon(
                              obscure ? FLucideIcons.eye : FLucideIcons.eyeOff,
                            ),
                          ),
                        ),
                        validator: (v) =>
                            v == null || v.isEmpty ? '请输入密码' : null,
                      ),
                      const SizedBox(height: 20),
                      LayoutBuilder(
                        builder: (context, bounds) {
                          final image = Semantics(
                            label: '验证码图片，点击刷新',
                            button: true,
                            child: InkWell(
                              onTap: loading || submitting ? null : load,
                              child: SizedBox(
                                width: 128,
                                height: 56,
                                child: loading
                                    ? const Center(
                                        child: SizedBox.square(
                                          dimension: 22,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                      )
                                    : challenge == null || imageFailed
                                    ? const Center(child: Text('点击重试'))
                                    : Image.memory(
                                        challenge!.image,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, _, _) {
                                          WidgetsBinding.instance
                                              .addPostFrameCallback((_) {
                                                if (mounted && !imageFailed) {
                                                  setState(
                                                    () => imageFailed = true,
                                                  );
                                                }
                                              });
                                          return const Center(
                                            child: Text('点击重试'),
                                          );
                                        },
                                      ),
                              ),
                            ),
                          );
                          final input = TextFormField(
                            controller: answer,
                            enabled: !submitting,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) => login(),
                            decoration: decoration('验证码'),
                            validator: (v) =>
                                v == null || v.trim().isEmpty ? '请输入验证码' : null,
                          );
                          return bounds.maxWidth < 330 ||
                                  MediaQuery.textScalerOf(context).scale(14) >
                                      18
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    input,
                                    const SizedBox(height: 12),
                                    image,
                                  ],
                                )
                              : Row(
                                  children: [
                                    Expanded(child: input),
                                    const SizedBox(width: 12),
                                    image,
                                  ],
                                );
                        },
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: loading || submitting ? null : load,
                          child: const Text('看不清，换一张'),
                        ),
                      ),
                      if (error case final message?)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              message,
                              style: TextStyle(
                                color: colors.destructive,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),
                      FButton(
                        onPress:
                            loading ||
                                submitting ||
                                session.restoring ||
                                challenge == null ||
                                imageFailed
                            ? null
                            : login,
                        child: Text(submitting ? '登录中…' : '登录'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
