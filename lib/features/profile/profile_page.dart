import '../../shared/state/app_state.dart';
import '../javdb/supplement_state.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/app_menu.dart';
import '../local_media/local_media_page.dart';
import '../local_media/local_media_tab.dart';
import 'appearance_menu.dart';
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
  late final content = TabController(length: 4, vsync: this);
  late final films = LocalFilmFilter(
    content,
    index: 3,
    preferences: ref.read(preferencesProvider),
    expanded: () => ref.read(supplementAvailableProvider),
  );
  void _filmsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    films.addListener(_filmsChanged);
  }

  @override
  void dispose() {
    films.dispose();
    content.dispose();
    super.dispose();
  }

  Future<void> _menu(BuildContext anchor) async {
    final person = ref.read(profileProvider).asData?.value;
    final action = await showAppMenu<String>(
      context,
      anchor: anchor,
      label: '账号与设置',
      builder: (_) => _ProfileMenu(signedIn: person?.signedIn ?? false),
    );
    if (!mounted ||
        action == null ||
        ref.read(profileProvider).asData?.value.owner != person?.owner) {
      return;
    }
    if (action != 'logout') {
      context.push(action);
      return;
    }
    if (!await confirm(
          context,
          '退出当前账号？',
          '保留账号缓存与草稿，返回访客资料库。',
          action: '退出登录',
        ) ||
        !mounted ||
        ref.read(profileProvider).asData?.value.owner != person?.owner) {
      return;
    }
    try {
      final warning = await ref.read(profileProvider.notifier).logout();
      if (mounted && warning != null) inform(context, warning);
    } catch (_) {
      if (mounted) inform(context, '退出未完成，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(supplementAvailableProvider);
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
          leading: Builder(
            builder: (anchor) => IconButton(
              tooltip: '账号与设置',
              icon: const Icon(FLucideIcons.menu),
              onPressed: () => _menu(anchor),
            ),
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
                onTap: films.onTap,
                isScrollable: true,
                tabAlignment: TabAlignment.center,
                tabs: [
                  for (final label in ['主题', '回复', '点评']) Tab(text: label),
                  films.tab,
                ],
              ),
            ),
          ),
        ),
      ],
      body: MyContentViews(
        controller: content,
        nested: true,
        localFilms: LocalMediaPage(
          pendingOnly: films.pending,
          source: films.source,
          nested: true,
          onShowPending: () => films.select(true),
        ),
      ),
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

class _ProfileMenu extends StatefulWidget {
  const _ProfileMenu({required this.signedIn});
  final bool signedIn;
  @override
  State<_ProfileMenu> createState() => _ProfileMenuState();
}

class _ProfileMenuState extends State<_ProfileMenu> {
  bool appearance = false;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !appearance,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && appearance) setState(() => appearance = false);
    },
    child: appearance
        ? AppearanceMenu(onBack: () => setState(() => appearance = false))
        : AppMenuList<String>(
            onSelected: (value) {
              if (value == 'appearance') {
                setState(() => appearance = true);
              } else {
                Navigator.pop(context, value);
              }
            },
            items: [
              AppMenuItem(
                value: widget.signedIn ? '/me/account' : '/me/login',
                label: widget.signedIn ? '账号详情' : '登录',
                icon: FLucideIcons.userRound,
                trailing: FLucideIcons.chevronRight,
              ),
              const AppMenuItem(
                value: '/me/local-media',
                label: '目录管理',
                icon: FLucideIcons.folderOpen,
                trailing: FLucideIcons.chevronRight,
              ),
              const AppMenuItem(
                value: '/me/history',
                label: '浏览历史',
                icon: FLucideIcons.history,
                trailing: FLucideIcons.chevronRight,
              ),
              if (widget.signedIn) ...[
                const AppMenuItem(
                  value: '/me/security',
                  label: '账号安全',
                  icon: FLucideIcons.shield,
                  trailing: FLucideIcons.chevronRight,
                  dividerBefore: true,
                ),
                const AppMenuItem(
                  value: '/me/privacy',
                  label: '隐私设置',
                  icon: FLucideIcons.lock,
                  trailing: FLucideIcons.chevronRight,
                ),
              ],
              const AppMenuItem(
                value: 'appearance',
                label: '外观设置',
                icon: FLucideIcons.sunMoon,
                trailing: FLucideIcons.chevronRight,
                dividerBefore: true,
              ),
              const AppMenuItem(
                value: '/me/supplement',
                label: '补充资源',
                icon: FLucideIcons.layers,
                trailing: FLucideIcons.chevronRight,
              ),
              const AppMenuItem(
                value: '/me/cache',
                label: '缓存管理',
                icon: FLucideIcons.hardDrive,
                trailing: FLucideIcons.chevronRight,
              ),
              const AppMenuItem(
                value: '/me/about',
                label: '关于 JNext',
                icon: FLucideIcons.info,
                trailing: FLucideIcons.chevronRight,
              ),
              const AppMenuItem(
                value: '/me/links',
                label: '站内链接',
                icon: FLucideIcons.link,
                trailing: FLucideIcons.chevronRight,
              ),
              if (widget.signedIn)
                const AppMenuItem(
                  value: 'logout',
                  label: '退出登录',
                  icon: FLucideIcons.logOut,
                  destructive: true,
                  dividerBefore: true,
                ),
            ],
          ),
  );
}
