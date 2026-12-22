import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import '../forum/forum_images.dart';
import 'account_avatar_preview.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'settings_components.dart';
import 'site_account.dart';
import 'site_daily_check.dart';
import 'site_profile_provider.dart';

/// My and Settings share this real profile; safety stays in Settings.
class SiteAccountOverview extends ConsumerWidget {
  const SiteAccountOverview({super.key, required this.uid});
  final String uid;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final own =
        ref.watch(profileProvider).asData?.value.owner == 'javbus:user:$uid';
    return PageFrame(
      title: own ? '个人信息' : '个人资料',
      maxWidth: SettingsMetrics.detailWidth,
      actions: [
        if (!own)
          TextButton.icon(
            onPressed: () => context.push('/me/chat/javbus:user:$uid'),
            icon: const Icon(FLucideIcons.mail, size: 20),
            label: const Text('私信'),
          ),
      ],
      child: ref
          .watch(siteProfileProvider(uid))
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Center(
              child: StatusView(
                message: error is CatalogFailure ? error.message : '资料读取失败',
                action: '重试',
                onAction: () => ref.invalidate(siteProfileProvider(uid)),
              ),
            ),
            data: (profile) {
              final credits = profile.fields.entries
                  .where((e) => _creditLabel.hasMatch(e.key))
                  .toList();
              final group = profile.fields.entries
                  .where((e) => RegExp(r'^(用户组|用戶組)$').hasMatch(e.key))
                  .firstOrNull
                  ?.value;
              final permissions = profile.fields.entries
                  .where(
                    (e) =>
                        _permissionLabel.hasMatch(e.key) &&
                        !RegExp(r'^(用户组|用戶組)$').hasMatch(e.key),
                  )
                  .toList();
              final signatures = profile.fields.entries
                  .where((e) => _signatureLabel.hasMatch(e.key))
                  .toList();
              final basic = profile.fields.entries
                  .where(
                    (e) =>
                        !_creditLabel.hasMatch(e.key) &&
                        !_permissionLabel.hasMatch(e.key) &&
                        !_signatureLabel.hasMatch(e.key) &&
                        !RegExp(
                          r'^(UID|用户\s*ID|用戶\s*ID)$',
                          caseSensitive: false,
                        ).hasMatch(e.key),
                  )
                  .toList();
              return RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(siteProfileProvider(uid));
                  await ref.read(siteProfileProvider(uid).future);
                },
                child: SettingsBody(
                  key: PageStorageKey('account-details-$uid'),
                  eager: true,
                  children: [
                    _Identity(profile: profile, group: group),
                    if (basic.isNotEmpty || own)
                      SettingsGroup(
                        title: '基本资料',
                        action: own
                            ? TextButton(
                                onPressed: () => context.push('/me/edit'),
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                  padding: const EdgeInsets.only(left: 10),
                                  textStyle: const TextStyle(fontSize: 12),
                                  foregroundColor: context.theme.colors.primary,
                                ),
                                child: const Text('编辑资料'),
                              )
                            : null,
                        children: [
                          for (final e in basic) SettingsField(e.key, e.value),
                        ],
                      ),
                    for (final signature in signatures)
                      SettingsGroup(
                        title: signature.key,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 17,
                              horizontal: 2,
                            ),
                            child: SelectableText(
                              signature.value,
                              style: const TextStyle(fontSize: 14, height: 1.9),
                            ),
                          ),
                        ],
                      ),
                    if (credits.isNotEmpty || own)
                      SettingsGroup(
                        title: own ? '积分与签到' : '积分',
                        children: [
                          if (credits.isNotEmpty) _Credits(entries: credits),
                          if (own) ...[
                            SettingsField(
                              '登录奖励',
                              ref.watch(siteDailyCheckProvider) ?? '等待首次前台核对',
                            ),
                            SettingsRow(
                              title: '积分记录与规则',
                              onTap: () => context.push('/me/credits'),
                            ),
                          ],
                        ],
                      ),
                    if (permissions.isNotEmpty || own)
                      SettingsGroup(
                        title: '等级与权限',
                        children: [
                          for (final e in permissions)
                            SettingsField(e.key, e.value),
                          if (own)
                            SettingsRow(
                              title: '查看完整权限',
                              onTap: () => context.push('/me/permissions'),
                            ),
                        ],
                      ),
                  ],
                ),
              );
            },
          ),
    );
  }
}

final _creditLabel = RegExp(r'積分|积分|里程|金錢|金钱');
final _permissionLabel = RegExp(r'等級|等级|用戶組|用户组|權限|权限');
final _signatureLabel = RegExp(r'^(个人签名|個人簽名|签名|簽名)$');

class _Identity extends ConsumerWidget {
  const _Identity({required this.profile, required this.group});
  final SiteProfile profile;
  final String? group;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = profile.avatar?.trim();
    final referer =
        'https://www.javbus.com/forum/home.php?mod=space&uid=${profile.uid}&do=profile';
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 28),
      child: Row(
        children: [
          ForumAvatar(
            name: profile.name,
            placeholder: SettingsAvatar(size: 64, name: profile.name),
            url: url,
            referer: referer,
            size: 64,
            onTapLabel: '预览头像',
            onTap: url == null || url.isEmpty
                ? null
                : () {
                    final owner = ref.read(profileProvider).asData?.value.owner;
                    if (owner == null) return;
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AccountAvatarPreview(
                          url: url,
                          referer: referer,
                          owner: owner,
                        ),
                      ),
                    );
                  },
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile.name,
                  style: const TextStyle(
                    fontSize: 22,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    if (group != null)
                      Text(
                        group!,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.theme.colors.primary,
                        ),
                      ),
                    SelectableText(
                      'UID ${profile.uid}',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Credits extends StatelessWidget {
  const _Credits({required this.entries});
  final List<MapEntry<String, String>> entries;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = math.max(
        1.0,
        MediaQuery.textScalerOf(context).scale(14) / 14,
      );
      final width = math.max(
        (bounds.maxWidth - 26) / 3,
        math.min(bounds.maxWidth, 80 * scale),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 1),
        child: Wrap(
          spacing: 12,
          runSpacing: 16,
          children: [
            for (final e in entries)
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      e.value,
                      style: const TextStyle(
                        fontSize: 23,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      e.key,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}
