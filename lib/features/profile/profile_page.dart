import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/state/app_state.dart';
import 'profile_repository.dart';
import 'site_messages.dart';
import 'site_daily_check.dart';
import 'site_account_pages.dart';
import '../forum/forum_images.dart';
import 'profile_widgets.dart';
import 'content_pages.dart';

class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});
  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage>
    with SingleTickerProviderStateMixin {
  late final content = TabController(length: 3, vsync: this);
  @override
  void dispose() {
    content.dispose();
    super.dispose();
  }

  Future<void> _appearance() async => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => Consumer(
      builder: (context, ref, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '外观',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              for (final (mode, title, icon) in [
                (ThemeMode.system, '跟随系统', FLucideIcons.monitor),
                (ThemeMode.light, '浅色', FLucideIcons.sun),
                (ThemeMode.dark, '深色', FLucideIcons.moon),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(icon, size: 22),
                  title: Text(title),
                  trailing: ref.watch(themeProvider) == mode
                      ? Icon(
                          FLucideIcons.check,
                          color: context.theme.colors.primary,
                        )
                      : null,
                  onTap: () async {
                    try {
                      await ref.read(themeProvider.notifier).select(mode);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('外观设置未保存，请重试')),
                        );
                      }
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    ),
  );
  Future<void> _menu() async {
    final signedIn = ref.read(profileProvider).asData?.value.signedIn ?? false;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * .68,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            children: [
              const ListTile(
                title: Text(
                  '账号与设置',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
              ),
              for (final item in [
                (
                  signedIn ? '账号详情' : '登录',
                  signedIn ? '/me/account' : '/me/login',
                  FLucideIcons.userRound,
                ),
                ('浏览历史', '/me/history', FLucideIcons.history),
                ('账号安全', '/me/security', FLucideIcons.shield),
                ('隐私设置', '/me/privacy', FLucideIcons.lock),
                ('缓存管理', '/me/cache', FLucideIcons.hardDrive),
                ('关于 JNext', '/me/about', FLucideIcons.info),
              ])
                ListTile(
                  leading: Icon(item.$3, size: 22),
                  title: Text(item.$1),
                  trailing: const Icon(FLucideIcons.chevronRight, size: 18),
                  onTap: () {
                    Navigator.pop(sheet);
                    context.push(item.$2);
                  },
                ),
              ListTile(
                leading: const Icon(FLucideIcons.sunMoon, size: 22),
                title: const Text('外观设置'),
                onTap: () {
                  Navigator.pop(sheet);
                  _appearance();
                },
              ),
              if (signedIn)
                ListTile(
                  leading: const Icon(FLucideIcons.logOut, size: 22),
                  title: const Text('退出登录'),
                  onTap: () async {
                    Navigator.pop(sheet);
                    try {
                      final warning = await ref
                          .read(profileProvider.notifier)
                          .logout();
                      if (mounted && warning != null) inform(context, warning);
                    } catch (_) {
                      if (mounted) inform(context, '退出未完成，请重试');
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final person = ref.watch(profileProvider).asData?.value;
    final signedIn = person?.signedIn ?? false;
    final title = signedIn ? person!.name : '你好，访客';
    final remote = person?.sessionValid == true
        ? ref
              .watch(siteProfileProvider(person!.owner.substring(12)))
              .asData
              ?.value
        : null;
    final unread = ref.watch(siteUnreadProvider)[person?.owner] ?? false;
    final group =
        person?.data['group'] ?? remote?.fields['用户组'] ?? remote?.fields['用戶組'];
    final mileage = person?.data['mileage'] ?? remote?.fields['里程'];
    final identity = !signedIn
        ? '登录 JavBus'
        : [
            if (group != null) '$group',
            if (mileage != null) '里程 $mileage',
          ].join(' · ');
    final reward = person?.isReal == true
        ? ref.watch(siteDailyCheckProvider) ?? '登录奖励待核对'
        : null;
    final sessionStatus = person?.data['sessionStatus'] as String?;
    final status = person?.isReal == true && !person!.sessionValid
        ? sessionStatus ?? '会话待验证'
        : reward;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final factor = scale < 1 ? 1.0 : scale;
    final toolbarHeight = 56.0 * factor;
    final categoriesHeight = 48.0 * factor;
    final colors = context.theme.colors;

    return NestedScrollView(
      headerSliverBuilder: (context, _) => [
        SliverAppBar(
          pinned: true,
          toolbarHeight: toolbarHeight,
          centerTitle: true,
          leading: IconButton(
            tooltip: '账号与设置',
            icon: const Icon(FLucideIcons.menu),
            onPressed: _menu,
          ),
          title: const Text(
            '我的',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          actions: [
            IconButton(
              key: const ValueKey('profile-messages'),
              tooltip: '消息',
              onPressed: () => context.push('/me/messages'),
              icon: Semantics(
                label: unread ? '有未读消息' : null,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(FLucideIcons.bell),
                    if (unread)
                      Positioned(
                        right: -3,
                        top: -2,
                        child: Container(
                          key: const ValueKey('unread-dot'),
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: colors.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: InkWell(
                  key: const ValueKey('account-area'),
                  onTap: () =>
                      context.push(signedIn ? '/me/account' : '/me/login'),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        remote != null
                            ? ForumAvatar(
                                name: remote.name,
                                url: remote.avatar,
                                referer:
                                    'https://www.javbus.com/forum/home.php?mod=space&uid=${remote.uid}&do=profile',
                                size: 48,
                              )
                            : PersonAvatar(
                                name: signedIn ? title : 'J',
                                size: 48,
                              ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (identity.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  identity,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                              if (status != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  status,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          FLucideIcons.chevronRight,
                          size: 18,
                          color: colors.mutedForeground,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _ProfileCategories(
            height: categoriesHeight,
            child: SizedBox(
              height: categoriesHeight,
              child: TabBar(
                key: const ValueKey('content-categories'),
                controller: content,
                isScrollable: true,
                tabAlignment: TabAlignment.center,
                tabs: [
                  for (final label in ['主题', '回复', '点评']) Tab(text: label),
                ],
              ),
            ),
          ),
        ),
      ],
      body: MyContentViews(controller: content, nested: true),
    );
  }
}

class _ProfileCategories extends SliverPersistentHeaderDelegate {
  const _ProfileCategories({required this.height, required this.child});
  final double height;
  final Widget child;
  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => ColoredBox(color: context.theme.colors.background, child: child);
  @override
  bool shouldRebuild(_ProfileCategories oldDelegate) =>
      height != oldDelegate.height || child != oldDelegate.child;
}
