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
import 'site_account.dart';
import 'site_daily_check.dart';
import 'site_profile_provider.dart';

class SiteAccountOverview extends ConsumerWidget {
  const SiteAccountOverview({super.key, required this.uid});
  final String uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ownAccount =
        ref.watch(profileProvider).asData?.value.owner == 'javbus:user:$uid';
    return PageFrame(
      title: ownAccount ? '账号详情' : '个人资料',
      actions: [
        if (!ownAccount)
          TextButton.icon(
            onPressed: () => context.push('/me/chat/javbus:user:$uid'),
            icon: const ExcludeSemantics(
              child: Icon(FLucideIcons.mail, size: 20),
            ),
            label: const Text('私信'),
          ),
      ],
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
            data: (profile) => LayoutBuilder(
              builder: (context, bounds) {
                final scale = math.max(
                  1.0,
                  MediaQuery.textScalerOf(context).scale(14) / 14,
                );
                final credits = profile.fields.entries
                    .where((e) => _creditLabel.hasMatch(e.key))
                    .toList();
                final permissions = profile.fields.entries
                    .where((e) => _permissionLabel.hasMatch(e.key))
                    .toList();
                final hasSummary =
                    ownAccount || credits.isNotEmpty || permissions.isNotEmpty;
                final wide = hasSummary && bounds.maxWidth >= 840 * scale;
                final group = profile.fields.entries
                    .where((e) => RegExp(r'^(用户组|用戶組)$').hasMatch(e.key))
                    .firstOrNull
                    ?.value;
                final basic = profile.fields.entries.where(
                  (e) =>
                      !_creditLabel.hasMatch(e.key) &&
                      !_permissionLabel.hasMatch(e.key) &&
                      !RegExp(
                        r'^(UID|用户\s*ID|用戶\s*ID)$',
                        caseSensitive: false,
                      ).hasMatch(e.key),
                );
                final left = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Identity(profile: profile, group: group),
                    const SizedBox(height: 24),
                    _AccountSection(
                      title: '基本资料',
                      action: !ownAccount
                          ? null
                          : TextButton.icon(
                              onPressed: () => context.push('/me/edit'),
                              icon: const ExcludeSemantics(
                                child: Icon(FLucideIcons.squarePen, size: 16),
                              ),
                              label: const Text('编辑资料'),
                              style: TextButton.styleFrom(
                                foregroundColor: context.theme.colors.primary,
                                minimumSize: const Size(48, 48),
                                textStyle: const TextStyle(fontSize: 13),
                              ),
                            ),
                      children: [
                        for (final entry in basic)
                          _AccountField(entry.key, entry.value),
                      ],
                    ),
                  ],
                );
                final right = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (ownAccount || credits.isNotEmpty)
                      _AccountSection(
                        title: ownAccount ? '积分与签到' : '积分',
                        children: [
                          if (credits.isNotEmpty)
                            _Credits(entries: credits, scale: scale),
                          if (ownAccount) ...[
                            _AccountField(
                              '登录奖励',
                              ref.watch(siteDailyCheckProvider) ?? '等待首次前台核对',
                            ),
                            const _AccountLink('积分记录与规则', '/me/credits'),
                          ],
                        ],
                      ),
                    if ((ownAccount || credits.isNotEmpty) &&
                        (ownAccount || permissions.isNotEmpty))
                      const SizedBox(height: 24),
                    if (ownAccount || permissions.isNotEmpty)
                      _AccountSection(
                        title: '等级与权限',
                        children: [
                          for (final entry in permissions)
                            _AccountField(entry.key, entry.value),
                          if (ownAccount)
                            const _AccountLink('查看完整权限', '/me/permissions'),
                        ],
                      ),
                  ],
                );
                return RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(siteProfileProvider(uid));
                    await ref.read(siteProfileProvider(uid).future);
                  },
                  child: SingleChildScrollView(
                    key: PageStorageKey('account-details-$uid'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      wide ? 32 : 20,
                      16,
                      wide ? 32 : 20,
                      32,
                    ),
                    child: wide
                        ? Row(
                            key: const ValueKey('account-columns'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: left),
                              const SizedBox(width: 40),
                              Expanded(child: right),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              left,
                              if (hasSummary) ...[
                                const SizedBox(height: 28),
                                right,
                              ],
                            ],
                          ),
                  ),
                );
              },
            ),
          ),
    );
  }
}

final _creditLabel = RegExp(r'積分|积分|里程|金錢|金钱');
final _permissionLabel = RegExp(r'等級|等级|用戶組|用户组|權限|权限');

class _Identity extends ConsumerWidget {
  const _Identity({required this.profile, required this.group});
  final SiteProfile profile;
  final String? group;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = profile.avatar?.trim();
    final referer =
        'https://www.javbus.com/forum/home.php?mod=space&uid=${profile.uid}&do=profile';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ForumAvatar(
          name: profile.name,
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
              const SizedBox(height: 4),
              Wrap(
                spacing: 10,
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
                  Text(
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
    );
  }
}

class _AccountSection extends StatelessWidget {
  const _AccountSection({
    required this.title,
    required this.children,
    this.action,
  });
  final String title;
  final List<Widget> children;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ?action,
          ],
        ),
      ),
      const SizedBox(height: 4),
      DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.theme.colors.border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ],
  );
}

class _AccountField extends StatelessWidget {
  const _AccountField(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 48),
    padding: const EdgeInsets.symmetric(vertical: 12),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: context.theme.colors.border)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(
          width:
              80 * math.max(1, MediaQuery.textScalerOf(context).scale(13) / 13),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: context.theme.colors.mutedForeground,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: SelectableText(
            value,
            style: const TextStyle(fontSize: 14, height: 1.5),
          ),
        ),
      ],
    ),
  );
}

class _AccountLink extends StatelessWidget {
  const _AccountLink(this.label, this.route);
  final String label, route;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: () => context.push(route),
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: context.theme.colors.border),
          ),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
            const SizedBox(width: 12),
            ExcludeSemantics(
              child: Icon(
                FLucideIcons.chevronRight,
                size: 16,
                color: context.theme.colors.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Credits extends StatelessWidget {
  const _Credits({required this.entries, required this.scale});
  final List<MapEntry<String, String>> entries;
  final double scale;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Wrap(
        spacing: 12,
        runSpacing: 16,
        children: [
          for (final entry in entries)
            SizedBox(
              width: math.max(
                (bounds.maxWidth - 24) / 3,
                math.min(bounds.maxWidth, 80 * scale),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    entry.value,
                    style: const TextStyle(
                      fontSize: 19,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.key,
                    style: TextStyle(
                      fontSize: 13,
                      color: context.theme.colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
