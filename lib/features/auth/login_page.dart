import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../profile/profile_widgets.dart';
import 'auth_models.dart';
import 'auth_repository.dart';

class SiteLoginPage extends ConsumerStatefulWidget {
  const SiteLoginPage({super.key});
  @override
  ConsumerState<SiteLoginPage> createState() => _SiteLoginPageState();
}

class _SiteLoginPageState extends ConsumerState<SiteLoginPage> {
  final form = GlobalKey<FormState>();
  final username = TextEditingController(),
      password = TextEditingController(),
      captcha = TextEditingController(),
      answer = TextEditingController();
  LoginChallenge? challenge;
  String question = '0';
  String? error;
  bool loading = false, submitting = false;
  late final auth = ref.read(authRepositoryProvider)!;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool imageOnly = false}) async {
    if (loading || submitting) return;
    setState(() {
      loading = true;
      error = null;
    });
    captcha.clear();
    try {
      final next = imageOnly
          ? await auth.refreshCaptcha()
          : await auth.beginLogin();
      if (mounted) {
        setState(() {
          challenge = next;
          if (!next.questions.containsKey(question)) question = '0';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e is CatalogFailure ? e.message : '登录表单读取失败，请重试';
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> submit() async {
    if (submitting ||
        loading ||
        challenge == null ||
        !form.currentState!.validate()) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      submitting = true;
      error = null;
    });
    try {
      await auth.login(
        username: username.text,
        password: password.text,
        captcha: captcha.text,
        question: question,
        answer: answer.text,
      );
      password.clear();
      answer.clear();
      captcha.clear();
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) {
        setState(() => error = e is CatalogFailure ? e.message : '登录未完成，请重试');
      }
      captcha.clear();
      try {
        final next = await auth.refreshCaptcha();
        if (mounted) setState(() => challenge = next);
      } catch (_) {
        if (mounted) setState(() => challenge = null);
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  @override
  void dispose() {
    auth.cancelLogin();
    for (final c in [username, password, captcha, answer]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !submitting,
    child: PageFrame(
      title: '登录',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const SizedBox(height: 24),
              const PersonAvatar(name: 'J', size: 64),
              const SizedBox(height: 24),
              const Text('使用 JavBus 网站账号登录', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: username,
                      enabled: !submitting,
                      decoration: const InputDecoration(labelText: '用户名'),
                      autofillHints: const [AutofillHints.username],
                      textInputAction: TextInputAction.next,
                      validator: (v) =>
                          v?.trim().isNotEmpty == true ? null : '请输入用户名',
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: password,
                      enabled: !submitting,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(labelText: '密码'),
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.next,
                      validator: (v) => v?.isNotEmpty == true ? null : '请输入密码',
                    ),
                    const SizedBox(height: 16),
                    if (challenge?.questions.isNotEmpty == true) ...[
                      DropdownButtonFormField<String>(
                        initialValue: question,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '安全提问'),
                        items: [
                          for (final e in challenge!.questions.entries)
                            DropdownMenuItem(
                              value: e.key,
                              child: Text(
                                e.value,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: submitting
                            ? null
                            : (v) => setState(() => question = v ?? '0'),
                      ),
                      if (question != '0') ...[
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: answer,
                          enabled: !submitting,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(
                            labelText: '安全提问答案',
                          ),
                          validator: (v) =>
                              question == '0' || v?.isNotEmpty == true
                              ? null
                              : '请输入答案',
                        ),
                      ],
                      const SizedBox(height: 16),
                    ],
                    if (challenge?.captchaScript != null) ...[
                      Wrap(
                        spacing: 16,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (challenge?.image != null)
                            Image.memory(
                              challenge!.image!,
                              width: 200,
                              height: 60,
                              fit: BoxFit.contain,
                              semanticLabel: '登录验证码',
                              errorBuilder: (_, _, _) =>
                                  const Text('验证码无法显示，请刷新'),
                            ),
                          TextButton(
                            onPressed: loading || submitting
                                ? null
                                : () => load(imageOnly: true),
                            child: const Text('换一张验证码'),
                          ),
                        ],
                      ),
                      TextFormField(
                        controller: captcha,
                        enabled: !submitting,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(labelText: '验证码'),
                        onFieldSubmitted: (_) => submit(),
                        validator: (v) =>
                            v?.trim().isNotEmpty == true ? null : '请输入验证码',
                      ),
                      const SizedBox(height: 20),
                    ],
                    if (loading)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          error!,
                          style: const TextStyle(height: 1.6),
                        ),
                      ),
                    FilledButton(
                      onPressed: loading || submitting || challenge == null
                          ? null
                          : submit,
                      child: Text(submitting ? '正在登录…' : '登录'),
                    ),
                    TextButton(
                      onPressed: loading || submitting ? null : () => load(),
                      child: const Text('刷新登录表单'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
