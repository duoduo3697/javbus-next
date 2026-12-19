import 'dart:io';

import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../app/scroll_behavior.dart';
import '../../shared/data/platform_actions.dart';
import 'zip_extractor.dart';
import 'activation_code.dart';

class ZipActivationApp extends StatelessWidget {
  const ZipActivationApp({
    super.key,
    required this.preferences,
    required this.onActivated,
  });
  final SharedPreferences preferences;
  final Future<void> Function() onActivated;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'JNext',
    scrollBehavior: appScrollBehavior,
    debugShowCheckedModeBanner: false,
    theme: AppTheme.material(AppTheme.light),
    darkTheme: AppTheme.material(AppTheme.dark),
    themeMode: switch (preferences.getString('theme')) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    },
    locale: const Locale('zh', 'CN'),
    localizationsDelegates: FLocalizations.localizationsDelegates,
    supportedLocales: FLocalizations.supportedLocales,
    builder: (context, child) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          systemNavigationBarIconBrightness: dark
              ? Brightness.light
              : Brightness.dark,
        ),
        child: FTheme(
          data: dark ? AppTheme.dark : AppTheme.light,
          child: child!,
        ),
      );
    },
    home: _ZipPage(preferences: preferences, onActivated: onActivated),
  );
}

class _ZipPage extends StatefulWidget {
  const _ZipPage({required this.preferences, required this.onActivated});
  final SharedPreferences preferences;
  final Future<void> Function() onActivated;
  @override
  State<_ZipPage> createState() => _ZipPageState();
}

class _ZipPageState extends State<_ZipPage> {
  final platform = const PlatformActions();
  String? message;
  bool busy = false;

  Future<void> select() async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    String? input, output;
    try {
      final selected = await platform.pickZip();
      if (selected == null) return;
      input = selected['path']!;
      final root = await platform.zipDirectory();
      final encrypted = await zipNeedsPassword(input);
      if (!mounted) return;
      if (encrypted) {
        final result = await showDialog<({String? output, bool activate})>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _PasswordDialog(path: input!, root: root),
        );
        if (result == null) return;
        if (result.activate) {
          try {
            if (!await widget.preferences.setBool(zipActivationKey, true)) {
              throw const ZipFailure('无法保存进入状态，请重试');
            }
          } on Object {
            // Legacy preferences update their memory cache before writing to disk.
            try {
              await widget.preferences.remove(zipActivationKey);
            } on Object {
              /* Keep the gate closed. */
            }
            throw const ZipFailure('无法保存进入状态，请重试');
          }
          await widget.onActivated();
          return;
        }
        output = result.output;
      } else {
        output = await extractZip(input, root);
      }
      if (!mounted || output == null) return;
      final folder = await platform.pickZipFolder();
      if (folder == null || !mounted) return;
      final saved = await platform.exportZip(output, folder, selected['name']!);
      if (saved == null) throw const ZipFailure('文件未保存，请重试');
      if (mounted) setState(() => message = '已解压到所选位置的 $saved 文件夹');
    } on ZipFailure catch (error) {
      if (mounted) setState(() => message = error.message);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => message = error.code == 'export_partial'
              ? '保存未完成，所选位置仍有部分文件，请检查后重试'
              : '无法读取或保存文件，请检查 ZIP、保存位置与可用空间',
        );
      }
    } on Object {
      if (mounted) setState(() => message = '处理未完成，请重试');
    } finally {
      if (output != null) {
        try {
          await Directory(output).delete(recursive: true);
        } on FileSystemException {
          /* Regenerable cache. */
        }
      }
      if (input != null) {
        try {
          await File(input).delete();
        } on FileSystemException {
          /* Regenerable cache. */
        }
      }
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FTappable(
                    semanticsLabel: '选择 ZIP 文件',
                    semanticsButton: true,
                    excludeSemantics: true,
                    onPress: busy ? null : select,
                    builder: (context, states, child) => DecoratedBox(
                      decoration: BoxDecoration(
                        color: states.contains(FTappableVariant.pressed)
                            ? context.theme.colors.muted
                            : context.theme.colors.background,
                        border: Border.all(color: context.theme.colors.border),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: child,
                    ),
                    child: SizedBox(
                      height: 216,
                      width: double.infinity,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            FLucideIcons.archive,
                            size: 48,
                            color: context.theme.colors.mutedForeground,
                          ),
                          const SizedBox(height: 20),
                          Text(
                            busy ? '正在处理…' : '仅支持 ZIP · 最大 32 MB',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: context.theme.colors.mutedForeground,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(message!, textAlign: TextAlign.center),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.path, required this.root});
  final String path, root;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final controller = TextEditingController();
  String? error;
  bool busy = false;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    if (controller.text.isEmpty) {
      setState(() => error = '请输入解压密码');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (matchesActivationCode(controller.text)) {
        Navigator.pop(context, (output: null, activate: true));
        return;
      }
      final output = await extractZip(
        widget.path,
        widget.root,
        password: controller.text,
      );
      if (mounted) {
        Navigator.pop(context, (output: output, activate: false));
      } else {
        await Directory(output).delete(recursive: true);
      }
    } on ZipFailure catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } on Object {
      if (mounted) setState(() => error = '解压未完成，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('输入解压密码', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              FTextField.password(
                control: .managed(controller: controller),
                label: const Text('解压密码'),
                autofocus: true,
                enabled: !busy,
                textInputAction: TextInputAction.done,
                error: error == null ? null : Text(error!),
                onSubmit: (_) => submit(),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  TextButton(
                    onPressed: busy ? null : submit,
                    child: Text(busy ? '解压中…' : '解压'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
