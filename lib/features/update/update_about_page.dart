import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/platform_actions.dart';
import '../../shared/widgets/copy_feedback.dart';
import '../profile/profile_widgets.dart';
import '../profile/settings_components.dart';
import 'app_update.dart';

final appInfoProvider = FutureProvider.autoDispose<Map<String, String>>(
  (ref) => ref.read(platformActionsProvider).systemInfo(),
);

class UpdateAboutPage extends ConsumerWidget {
  const UpdateAboutPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(appInfoProvider).asData?.value;
    return PageFrame(
      title: '关于 JNext',
      child: SettingsBody(
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 18, bottom: 24),
            child: Text(
              'JNext',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
            ),
          ),
          SettingsGroup(
            children: [
              SettingsRow(
                title: '版本与更新',
                icon: FLucideIcons.info,
                value: info?['version'],
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => const SettingsDetailScope(
                      hideHeader: false,
                      child: VersionUpdatePage(),
                    ),
                  ),
                ),
              ),
              SettingsRow(
                title: '许可与开源声明',
                icon: FLucideIcons.info,
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'JNext',
                  applicationVersion: info?['version'],
                  applicationLegalese: '自有代码采用 JNext 自定义源码许可；第三方依赖按各自许可提供。',
                ),
              ),
              SettingsRow(
                title: '反馈与建议',
                icon: FLucideIcons.info,
                onTap: () async {
                  final feedback = AppFeedbackTarget(context);
                  try {
                    await ref
                        .read(platformActionsProvider)
                        .openExternal(
                          Uri.parse(
                            'https://github.com/duoduo3697/javbus-next/issues',
                          ),
                        );
                  } catch (_) {
                    feedback.show('未能打开反馈页面，请重试');
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A separate task in the existing detail Navigator; actions use a single
/// clickable row, without a second outlined/filled button inside the card.
class VersionUpdatePage extends ConsumerWidget {
  const VersionUpdatePage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateProvider);
    final info = ref.watch(appInfoProvider).asData?.value;
    final controller = ref.read(appUpdateProvider.notifier);
    return PageFrame(
      title: '版本与更新',
      child: SettingsBody(
        children: [
          SettingsGroup(
            children: [
              SettingsRow(title: '当前版本', value: info?['version'] ?? '正在读取…'),
              SettingsRow(
                title: '检查更新',
                onTap: state.busy ? null : controller.check,
                trailing: state.busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
              ),
            ],
          ),
          if (state.message case final message?)
            Padding(
              padding: const EdgeInsets.only(bottom: 25),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: const TextStyle(fontSize: 14, height: 1.7),
                ),
              ),
            ),
          if (state.release case final release?)
            SettingsGroup(
              title: '可用更新',
              children: [
                SettingsField('版本', release.name),
                if (release.notes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: SelectableText(
                      release.notes,
                      style: const TextStyle(fontSize: 14, height: 1.7),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (state.received > 0 ||
                          state.busy ||
                          state.complete) ...[
                        LinearProgressIndicator(
                          value: (state.received / release.size).clamp(0, 1),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Text(
                        '${(state.received / 1024 / 1024).toStringAsFixed(1)} / ${(release.size / 1024 / 1024).toStringAsFixed(1)} MB',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (!state.complete)
                  SettingsRow(
                    title: state.busy
                        ? '暂停下载'
                        : state.received > 0
                        ? '继续下载'
                        : '下载 APK',
                    onTap: state.busy ? controller.pause : controller.start,
                  )
                else
                  SettingsRow(
                    title: '安装更新',
                    onTap: () async {
                      final feedback = AppFeedbackTarget(context);
                      try {
                        final opened = await controller.install();
                        feedback.show(
                          opened ? '已打开系统安装界面' : '请允许安装此来源的应用，返回后再次点击安装',
                          kind: opened
                              ? AppFeedbackKind.success
                              : AppFeedbackKind.info,
                        );
                      } catch (_) {
                        feedback.show('未能打开安装界面，请重新核对安装包');
                      }
                    },
                  ),
              ],
            ),
          SettingsGroup(
            children: [
              SettingsRow(
                title: '复制版本与系统信息',
                onTap: () async {
                  final feedback = AppFeedbackTarget(context);
                  try {
                    final data = await ref
                        .read(platformActionsProvider)
                        .systemInfo();
                    if (context.mounted && feedback.isCurrent) {
                      await copyText(
                        context,
                        'JNext ${data['version']}\n${data['system']}\n${data['device']}',
                      );
                    }
                  } catch (_) {
                    feedback.show('未能读取版本信息，请重试');
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
