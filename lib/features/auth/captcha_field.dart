import 'dart:typed_data';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'login_decoration.dart';

class CaptchaField extends StatelessWidget {
  const CaptchaField({
    super.key,
    required this.captcha,
    required this.image,
    required this.loading,
    required this.submitting,
    required this.captchaFailed,
    required this.imageFailed,
    required this.reload,
    this.submit,
    this.imageLabel = '验证码图片',
  });
  final TextEditingController captcha;
  final Uint8List? image;
  final bool loading, submitting, captchaFailed;
  final VoidCallback imageFailed, reload;
  final VoidCallback? submit;
  final String imageLabel;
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

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final imageWidth = (bounds.maxWidth * .30).clamp(72.0, 112.0);
      final refresh = !loading && !submitting;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field(
            '验证码',
            TextFormField(
              key: const ValueKey('login-captcha'),
              controller: captcha,
              enabled: !submitting && !loading,
              readOnly: captchaFailed,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              decoration: loginDecoration(
                context,
                '输入验证码',
                suffix: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      key: const ValueKey('login-captcha-refresh'),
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
                          onTap: refresh ? reload : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 10,
                            ),
                            child: loading
                                ? const Center(
                                    child: SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  )
                                : captchaFailed || image == null
                                ? const Icon(FLucideIcons.imageOff, size: 20)
                                : ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.memory(
                                      image!,
                                      fit: BoxFit.contain,
                                      semanticLabel: imageLabel,
                                      errorBuilder: (_, _, _) {
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                              if (context.mounted &&
                                                  identical(
                                                    context
                                                        .findAncestorWidgetOfExactType<
                                                          CaptchaField
                                                        >()
                                                        ?.image,
                                                    image,
                                                  ) &&
                                                  !captchaFailed) {
                                                imageFailed();
                                              }
                                            });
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
                    const SizedBox(width: 4),
                  ],
                ),
              ),
              onFieldSubmitted: submit == null ? null : (_) => submit!(),
              validator: (v) => v?.trim().isNotEmpty == true ? null : '请输入验证码',
            ),
          ),
          if (captchaFailed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '验证码加载失败，点击图片重试',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.theme.colors.destructive,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

mixin FormCaptcha<T extends StatefulWidget> on State<T> {
  final code = TextEditingController();
  Uint8List? captcha;
  bool changingCode = false, codeFailed = false;
  int _version = 0;
  bool get codeBlocked => changingCode || codeFailed;

  Future<void> changeCode(Future<Uint8List?> Function() read) async {
    final version = ++_version;
    code.clear();
    setState(() {
      changingCode = true;
      codeFailed = false;
      captcha = null;
    });
    Uint8List? next;
    try {
      next = await read();
    } on Object {
      next = null;
    }
    if (!mounted || version != _version) return;
    setState(() {
      captcha = next;
      codeFailed = next == null;
      changingCode = false;
    });
  }

  Widget codeField(bool disabled, Future<Uint8List?> Function() read) =>
      CaptchaField(
        captcha: code,
        image: captcha,
        loading: changingCode,
        submitting: disabled,
        captchaFailed: codeFailed,
        reload: () => changeCode(read),
        imageFailed: () => setState(() => codeFailed = true),
      );
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }
}
