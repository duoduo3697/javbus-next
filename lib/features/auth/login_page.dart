import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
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
  String? error, formError;
  bool loading = false, submitting = false, captchaFailed = false;
  bool questionsExpanded = false, hidePassword = true;
  late final auth = ref.read(authRepositoryProvider)!;
  bool get needsCaptcha => challenge?.captchaScript != null;
  bool get canSubmit =>
      !loading &&
      !submitting &&
      challenge != null &&
      (!needsCaptcha || !captchaFailed && challenge!.image != null);

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool imageOnly = false}) async {
    if (loading || submitting) return;
    setState(() {
      loading = true;
      formError = null;
      captchaFailed = false;
    });
    captcha.clear();
    try {
      final next = imageOnly && auth.challenge != null
          ? await auth.refreshCaptcha()
          : await auth.beginLogin();
      if (mounted) {
        setState(() {
          challenge = next;
          if (!next.questions.containsKey(question)) {
            question = '0';
            answer.clear();
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          // A failed image request must not discard the form needed to retry it.
          challenge = auth.challenge;
          captchaFailed = needsCaptcha;
          if (!needsCaptcha) {
            formError = e is CatalogFailure ? e.message : '连接未完成，请重试';
          }
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> submit() async {
    if (!canSubmit) return;
    if (question != '0' && answer.text.isEmpty && !questionsExpanded) {
      setState(() => questionsExpanded = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) form.currentState?.validate();
      });
      return;
    }
    if (!form.currentState!.validate()) return;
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
      if (!mounted) return;
      setState(() {
        error = e is CatalogFailure ? e.message : '登录未完成，请重试';
        captchaFailed = false;
      });
      captcha.clear();
      try {
        final next = await auth.refreshCaptcha();
        if (mounted) setState(() => challenge = next);
      } catch (_) {
        if (mounted) {
          setState(() {
            challenge = auth.challenge;
            captchaFailed = needsCaptcha;
            if (challenge == null) formError = '登录暂不可用，请重试';
          });
        }
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  void imageFailed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !captchaFailed) setState(() => captchaFailed = true);
    });
  }

  @override
  void dispose() {
    auth.cancelLogin();
    for (final c in [username, password, captcha, answer]) {
      c.dispose();
    }
    super.dispose();
  }

  InputDecoration decoration(String hint, {Widget? suffix}) {
    final colors = context.theme.colors;
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: color, width: width),
        );
    return InputDecoration(
      hintText: hint,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      constraints: const BoxConstraints(minHeight: 56),
      border: border(colors.border),
      enabledBorder: border(colors.border),
      disabledBorder: border(colors.border),
      focusedBorder: border(colors.primary, 1.5),
      errorBorder: border(colors.destructive),
      focusedErrorBorder: border(colors.destructive, 1.5),
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minHeight: 56),
    );
  }

  Widget field(String label, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
      const SizedBox(height: 8),
      Semantics(label: label, child: child),
    ],
  );

  Widget captchaField() => LayoutBuilder(
    builder: (context, bounds) {
      final imageWidth = (bounds.maxWidth * .30).clamp(72.0, 112.0);
      final refresh = !loading && !submitting;
      return field(
        '验证码',
        TextFormField(
          key: const ValueKey('login-captcha'),
          controller: captcha,
          enabled: !submitting && !loading,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          decoration: decoration(
            '输入验证码',
            suffix: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: imageWidth,
                  height: 56,
                  child: Semantics(
                    label: loading
                        ? '正在加载验证码'
                        : captchaFailed
                        ? '重试加载验证码'
                        : '更换验证码图片',
                    button: true,
                    child: InkWell(
                      onTap: refresh ? () => load(imageOnly: true) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 10,
                        ),
                        child: loading || submitting
                            ? const Center(
                                child: SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : captchaFailed || challenge?.image == null
                            ? const Icon(FLucideIcons.imageOff, size: 20)
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.memory(
                                  challenge!.image!,
                                  fit: BoxFit.contain,
                                  semanticLabel: '登录验证码',
                                  errorBuilder: (_, _, _) {
                                    imageFailed();
                                    return const Icon(
                                      FLucideIcons.imageOff,
                                      size: 20,
                                    );
                                  },
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
                Container(
                  width: 1,
                  height: 24,
                  color: context.theme.colors.border,
                ),
                IconButton(
                  tooltip: '刷新验证码',
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 56,
                  ),
                  onPressed: refresh ? () => load(imageOnly: true) : null,
                  icon: const Icon(FLucideIcons.refreshCw, size: 20),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
          onFieldSubmitted: (_) => submit(),
          validator: (v) => v?.trim().isNotEmpty == true ? null : '请输入验证码',
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !submitting,
    child: PageFrame(
      title: '登录',
      child: LayoutBuilder(
        builder: (context, bounds) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0, bounds.maxHeight - 56),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Form(
                  key: form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Image.asset(
                          Theme.of(context).brightness == Brightness.dark
                              ? 'assets/branding/jnext-icon_dark.png'
                              : 'assets/branding/jnext-icon.png',
                          width: 56,
                          height: 56,
                          semanticLabel: 'JNext',
                        ),
                      ),
                      const SizedBox(height: 24),
                      field(
                        '用户名',
                        TextFormField(
                          key: const ValueKey('login-username'),
                          controller: username,
                          enabled: !submitting,
                          decoration: decoration('请输入用户名'),
                          autofillHints: const [AutofillHints.username],
                          textInputAction: TextInputAction.next,
                          validator: (v) =>
                              v?.trim().isNotEmpty == true ? null : '请输入用户名',
                        ),
                      ),
                      const SizedBox(height: 20),
                      field(
                        '密码',
                        TextFormField(
                          key: const ValueKey('login-password'),
                          controller: password,
                          enabled: !submitting,
                          obscureText: hidePassword,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: decoration(
                            '请输入密码',
                            suffix: IconButton(
                              tooltip: hidePassword ? '显示密码' : '隐藏密码',
                              constraints: const BoxConstraints.tightFor(
                                width: 48,
                                height: 56,
                              ),
                              onPressed: submitting
                                  ? null
                                  : () => setState(
                                      () => hidePassword = !hidePassword,
                                    ),
                              icon: Icon(
                                hidePassword
                                    ? FLucideIcons.eyeOff
                                    : FLucideIcons.eye,
                                size: 20,
                              ),
                            ),
                          ),
                          autofillHints: const [AutofillHints.password],
                          textInputAction: TextInputAction.next,
                          validator: (v) =>
                              v?.isNotEmpty == true ? null : '请输入密码',
                        ),
                      ),
                      if (challenge?.questions.keys.any((key) => key != '0') ==
                          true) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 0,
                              ),
                              minimumSize: const Size(48, 48),
                              foregroundColor:
                                  context.theme.colors.mutedForeground,
                            ),
                            onPressed: submitting
                                ? null
                                : () => setState(
                                    () =>
                                        questionsExpanded = !questionsExpanded,
                                  ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    question == '0' ? '安全提问（可选）' : '安全提问（已选择）',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  questionsExpanded
                                      ? FLucideIcons.chevronUp
                                      : FLucideIcons.chevronDown,
                                  size: 16,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (questionsExpanded) ...[
                          DropdownButtonFormField<String>(
                            key: ValueKey('login-question-$question'),
                            initialValue: question,
                            isExpanded: true,
                            decoration: decoration('选择安全提问'),
                            items: [
                              for (final e in challenge!.questions.entries)
                                DropdownMenuItem(
                                  value: e.key,
                                  child: Text(
                                    e.key == '0' ? '不使用安全提问' : e.value,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: submitting
                                ? null
                                : (value) => setState(() {
                                    question = value ?? '0';
                                    if (question == '0') answer.clear();
                                  }),
                          ),
                          if (question != '0') ...[
                            const SizedBox(height: 16),
                            field(
                              '安全提问答案',
                              TextFormField(
                                key: const ValueKey('login-answer'),
                                controller: answer,
                                enabled: !submitting,
                                obscureText: true,
                                autocorrect: false,
                                enableSuggestions: false,
                                decoration: decoration('请输入答案'),
                                textInputAction: TextInputAction.next,
                                validator: (v) =>
                                    v?.isNotEmpty == true ? null : '请输入答案',
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                        ],
                      ] else
                        const SizedBox(height: 20),
                      if (needsCaptcha) ...[
                        captchaField(),
                        if (loading || captchaFailed)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                loading ? '正在加载验证码…' : '验证码加载失败，点击图片或刷新图标重试',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: captchaFailed
                                      ? context.theme.colors.destructive
                                      : context.theme.colors.mutedForeground,
                                ),
                              ),
                            ),
                          ),
                      ],
                      if (loading && challenge == null)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        ),
                      if (formError != null)
                        Row(
                          children: [
                            Expanded(child: Text(formError!)),
                            IconButton(
                              tooltip: '重新加载',
                              onPressed: loading || submitting
                                  ? null
                                  : () => load(),
                              icon: const Icon(
                                FLucideIcons.refreshCw,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              error!,
                              style: TextStyle(
                                height: 1.6,
                                color: context.theme.colors.destructive,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 24),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: context.theme.colors.primary,
                          foregroundColor:
                              context.theme.colors.primaryForeground,
                          minimumSize: const Size.fromHeight(52),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: canSubmit ? submit : null,
                        child: Text(submitting ? '正在登录…' : '登录'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
