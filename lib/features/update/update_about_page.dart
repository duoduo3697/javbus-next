import 'package:flutter_riverpod/flutter_riverpod.dart';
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
    final state = ref.watch(appUpdateProvider),
        info = ref.watch(appInfoProvider).asData?.value;
    return PageFrame(
      title: '关于 JNext',
      child: SettingsBody(
        children: [
          Center(
            child: Image.asset(
              Theme.of(context).brightness == Brightness.dark
                  ? 'assets/branding/jnext-icon_dark.png'
                  : 'assets/branding/jnext-icon.png',
              width: 64,
              height: 64,
              semanticLabel: 'JNext',
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'JNext',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('轻量、好看、易维护的跨平台社区客户端'),
          ),
          SettingsGroup(
            children: [
              SettingsRow(title: '当前版本', value: info?['version'] ?? '正在读取…'),
            ],
          ),
          SettingsGroup(
            title: '版本更新',
            children: [
              if (state.message != null) ...[
                Text(state.message!, style: const TextStyle(height: 1.7)),
                const SizedBox(height: 12),
              ],
              OutlinedButton(
                onPressed: state.busy
                    ? null
                    : () => ref.read(appUpdateProvider.notifier).check(),
                child: const Text('检查更新'),
              ),
              if (state.release case final release?) ...[
                const SizedBox(height: 12),
                Text(
                  release.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                SelectableText(release.notes),
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value: (state.received / release.size).clamp(0, 1),
                ),
                Text(
                  '${(state.received / 1024 / 1024).toStringAsFixed(1)} / ${(release.size / 1024 / 1024).toStringAsFixed(1)} MB',
                ),
                if (!state.complete)
                  FilledButton(
                    onPressed: () => state.busy
                        ? ref.read(appUpdateProvider.notifier).pause()
                        : ref.read(appUpdateProvider.notifier).start(),
                    child: Text(
                      state.busy
                          ? '暂停下载'
                          : state.received > 0
                          ? '继续下载'
                          : '下载 APK',
                    ),
                  )
                else
                  FilledButton(
                    onPressed: () async {
                      try {
                        final opened = await ref
                            .read(appUpdateProvider.notifier)
                            .install();
                        if (context.mounted) {
                          inform(
                            context,
                            opened ? '已打开系统安装界面' : '请允许安装此来源的应用，返回后再次点击安装',
                          );
                        }
                      } catch (_) {
                        if (context.mounted) {
                          inform(context, '未能打开安装界面，请重新核对安装包');
                        }
                      }
                    },
                    child: const Text('安装更新'),
                  ),
              ],
            ],
          ),
          AsyncButton(
            label: '复制版本与系统信息',
            outline: true,
            action: () async {
              final data = await ref.read(platformActionsProvider).systemInfo();
              if (context.mounted) {
                await copyText(
                  context,
                  'JNext ${data['version']}\n${data['system']}\n${data['device']}',
                );
              }
            },
          ),
          const SizedBox(height: 12),
          AsyncButton(
            label: '前往 GitHub Issues 反馈',
            outline: true,
            action: () => ref
                .read(platformActionsProvider)
                .openExternal(
                  Uri.parse('https://github.com/duoduo3697/javbus-next/issues'),
                ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: 'JNext',
              applicationVersion: info?['version'],
              applicationLegalese: '自有代码采用 JNext 自定义源码许可；第三方依赖按各自许可提供。',
            ),
            child: const Text('许可信息'),
          ),
        ],
      ),
    );
  }
}
