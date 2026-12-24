import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/state/app_state.dart';
import '../../shared/widgets/movie_cards.dart';
import '../../shared/widgets/app_feedback.dart';
import '../auth/auth_repository.dart';
import '../backup/backup_page.dart';
import '../backup/backup_models.dart';
import '../javdb/supplement_page.dart';
import '../javdb/supplement_state.dart';
import '../local_media/local_media_page.dart';
import '../local_media/local_media_repository.dart';
import '../update/update_about_page.dart';
import '../forum/forum_images.dart';
import 'account_pages.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'settings_components.dart';
import 'settings_pages.dart';
import 'site_avatar_page.dart';
import 'site_links_page.dart';
import 'site_profile_provider.dart';

class SettingsCenter extends ConsumerStatefulWidget {
  const SettingsCenter({super.key, this.section});
  final String? section;
  @override
  ConsumerState<SettingsCenter> createState() => _SettingsCenterState();
  static bool landscape(BuildContext context) => SettingsMetrics.wide(context);
}

class _SettingsCenterState extends ConsumerState<SettingsCenter> {
  final detailKey = GlobalKey<_SettingsDetailNavigatorState>();
  void back(BuildContext context, {bool leave = false}) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(leave ? '/me' : '/me/settings');
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(profileProvider).asData?.value.signedIn == true;
    final wide = SettingsCenter.landscape(context);
    final current =
        widget.section ?? (wide ? (signedIn ? 'account' : 'appearance') : null);
    Widget destination() => switch (current) {
      'account' => const AccountPage(),
      'security' => const AccountFormPage(kind: 'security'),
      'privacy' => const AccountFormPage(kind: 'privacy'),
      'edit' => const AccountFormPage(kind: 'profile'),
      'avatar' => const SiteAvatarPage(),
      'credits' => const AccountDetailPage(permissions: false),
      'permissions' => const AccountDetailPage(permissions: true),
      'supplement' => const SupplementPage(),
      'local-media' => const LocalMediaPage(management: true),
      'history' => const BrowsingPage(),
      'backup' => const BackupPage(),
      'appearance' => const SettingsAppearancePage(),
      'links' => const SiteLinksPage(),
      'about' => const UpdateAboutPage(),
      'cache' => const CachePage(),
      _ => const SizedBox.shrink(),
    };
    if (!wide && current != null) {
      return SettingsDetailScope(
        hideHeader: false,
        onBack: () => back(context),
        child: _SettingsDetailNavigator(key: detailKey, child: destination()),
      );
    }
    if (!wide) {
      return Scaffold(
        appBar: MediaQuery.sizeOf(context).shortestSide >= 600
            ? AppBar(
                automaticallyImplyLeading: false,
                titleSpacing: 0,
                toolbarHeight: 76,
                title: SettingsToolbar(
                  home: true,
                  title: const Text('设置'),
                  leading: context.canPop()
                      ? BackButton(onPressed: () => back(context, leave: true))
                      : null,
                ),
              )
            : AppBar(
                title: const Text(
                  '设置',
                  style: TextStyle(
                    fontSize: 29,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -1,
                  ),
                ),
                toolbarHeight: 76,
              ),
        body: const SafeArea(top: false, child: _SettingsNavigation()),
      );
    }
    final nested = const {
      'edit',
      'avatar',
      'credits',
      'permissions',
    }.contains(current);
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            SizedBox(
              width: SettingsMetrics.sidebarWidth,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    right: BorderSide(color: context.theme.colors.border),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 20, 18, 16),
                      child: Row(
                        children: [
                          BackButton(
                            onPressed: () => back(context, leave: true),
                          ),
                          const SizedBox(width: 2),
                          const Text(
                            '设置',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _SettingsNavigation(
                        selected: nested ? 'account' : current,
                        compact: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SettingsDetailScope(
                hideHeader: !nested,
                onBack: nested ? () => back(context) : null,
                child: Padding(
                  padding: EdgeInsets.only(top: nested ? 0 : 28),
                  child: KeyedSubtree(
                    key: ValueKey(current),
                    child: _SettingsDetailNavigator(
                      key: detailKey,
                      child: destination(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsDetailNavigator extends StatefulWidget {
  const _SettingsDetailNavigator({super.key, required this.child});
  final Widget child;
  @override
  State<_SettingsDetailNavigator> createState() =>
      _SettingsDetailNavigatorState();
}

class _SettingsDetailNavigatorState extends State<_SettingsDetailNavigator> {
  final navigator = GlobalKey<NavigatorState>();
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    child: NavigatorPopHandler<Object?>(
      // Respect the active settings page’s PopScope (e.g. history selection).
      onPopWithResult: (result) => navigator.currentState!.maybePop(result),
      child: Navigator(
        key: navigator,
        observers: [AppFeedbackObserver()],
        onGenerateRoute: (_) =>
            MaterialPageRoute<void>(builder: (_) => widget.child),
      ),
    ),
  );
}

class _SettingsNavigation extends ConsumerStatefulWidget {
  const _SettingsNavigation({this.selected, this.compact = false});
  final String? selected;
  final bool compact;
  @override
  ConsumerState<_SettingsNavigation> createState() =>
      _SettingsNavigationState();
}

class _SettingsNavigationState extends ConsumerState<_SettingsNavigation> {
  final selectedKey = GlobalKey();
  bool get compact => widget.compact;
  String? get selected => widget.selected;

  @override
  void initState() {
    super.initState();
    revealSelection();
  }

  @override
  void didUpdateWidget(_SettingsNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != selected || oldWidget.compact != compact) {
      revealSelection();
    }
  }

  void revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !compact) return;
      final target = selectedKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(profileProvider, (previous, next) {
      if (previous?.asData?.value.signedIn != next.asData?.value.signedIn) {
        revealSelection();
      }
    });
    final person = ref.watch(profileProvider).asData?.value;
    final signedIn = person?.signedIn == true;
    final theme = ref.watch(themeProvider);
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final cache = ref.watch(cacheBytesProvider).asData?.value;
    final connected = ref.watch(supplementAvailableProvider);
    void open(String name) {
      if (compact) {
        context.replace('/me/$name');
      } else {
        context.push('/me/$name');
      }
    }

    Widget entry(String id, String title, IconData icon, {String? value}) =>
        compact
        ? SettingsNavigationRow(
            key: selected == id ? selectedKey : null,
            title: title,
            icon: icon,
            value: value,
            selected: selected == id,
            onTap: () => open(id),
          )
        : SettingsRow(
            title: title,
            icon: icon,
            value: value,
            selected: selected == id,
            onTap: () => open(id),
          );
    final sections = [
      (
        '账号与安全',
        <Widget>[
          entry(
            'supplement',
            '补充资源',
            FLucideIcons.layers,
            value: connected ? '已连接' : null,
          ),
          if (signedIn) ...[
            entry('security', '账号安全', FLucideIcons.shield),
            entry('privacy', '隐私设置', FLucideIcons.lock),
          ],
        ],
      ),
      (
        '内容与存储',
        <Widget>[
          _DirectorySettingsEntry(
            builder: (value) =>
                entry('local-media', '目录管理', FLucideIcons.folder, value: value),
          ),
          entry('history', '浏览历史', FLucideIcons.history),
          entry('backup', '备份与恢复', FLucideIcons.archiveRestore),
          entry(
            'cache',
            '缓存管理',
            FLucideIcons.hardDrive,
            value: cache == null ? null : backupBytes(cache),
          ),
        ],
      ),
      (
        '通用',
        <Widget>[
          entry(
            'appearance',
            '外观',
            FLucideIcons.palette,
            value: switch (theme) {
              ThemeMode.light => '浅色',
              ThemeMode.dark => '深色',
              _ => '跟随系统',
            },
          ),
          entry('links', '站内链接', FLucideIcons.link),
        ],
      ),
      ('关于', <Widget>[entry('about', '关于 JNext', FLucideIcons.info)]),
    ];
    final remote = signedIn && person?.data['uid'] is String
        ? ref
              .watch(siteProfileProvider(person!.data['uid'] as String))
              .asData
              ?.value
        : null;
    final profile = compact
        ? entry(
            signedIn ? 'account' : 'login',
            signedIn ? '个人信息' : '登录',
            FLucideIcons.userRound,
          )
        : Material(
            color: SettingsMetrics.surface(context),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => open(signedIn ? 'account' : 'login'),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: tablet ? 88 : 84),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      if (remote != null)
                        ForumAvatar(
                          name: remote.name,
                          placeholder: SettingsAvatar(
                            size: 44,
                            name: remote.name,
                          ),
                          url: remote.avatar,
                          referer:
                              'https://www.javbus.com/forum/home.php?mod=space&uid=${remote.uid}&do=profile',
                          size: 44,
                        )
                      else
                        SettingsAvatar(
                          name: signedIn ? person!.name : 'J',
                          size: 44,
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              signedIn ? person!.name : '访客',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              signedIn ? '个人信息' : '登录',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.theme.colors.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        FLucideIcons.chevronRight,
                        size: 15,
                        color: context.theme.colors.mutedForeground,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
    final auth = ref.watch(authRepositoryProvider);
    return SettingsBody(
      eager: compact,
      padding: EdgeInsets.fromLTRB(
        compact ? 18 : SettingsMetrics.inset(context),
        compact ? 0 : 12,
        compact ? 18 : SettingsMetrics.inset(context),
        compact ? 18 : 28,
      ),
      children: [
        profile,
        SizedBox(height: compact ? 24 : (tablet ? 28 : 25)),
        for (final (title, children) in sections)
          if (compact) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  fontWeight: FontWeight.w500,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
            ),
            ...children,
            const SizedBox(height: 15),
          ] else
            SettingsGroup(title: title, children: children),
        if (signedIn || auth?.user != null)
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(vertical: 10),
              textStyle: const TextStyle(fontSize: 13, height: 1.5),
            ),
            onPressed: () async {
              final owner = person?.owner;
              if (!await confirm(
                context,
                '退出当前账号？',
                '保留账号缓存与草稿，返回访客资料库。',
                action: '退出登录',
              )) {
                return;
              }
              if (!context.mounted ||
                  ref.read(profileProvider).asData?.value.owner != owner) {
                return;
              }
              try {
                final warning = signedIn
                    ? await ref.read(profileProvider.notifier).logout()
                    : await auth!.logout();
                if (context.mounted) {
                  context.go('/me');
                  if (warning != null) inform(context, warning);
                }
              } catch (_) {
                if (context.mounted) inform(context, '退出未完成，请重试');
              }
            },
            child: Text(
              signedIn ? '退出登录' : '退出缓存账号',
              style: TextStyle(
                color: context.theme.colors.primary,
                fontSize: 14,
              ),
            ),
          ),
      ],
    );
  }
}

class SettingsAppearancePage extends ConsumerStatefulWidget {
  const SettingsAppearancePage({super.key});
  @override
  ConsumerState<SettingsAppearancePage> createState() =>
      _SettingsAppearancePageState();
}

class _SettingsAppearancePageState
    extends ConsumerState<SettingsAppearancePage> {
  bool saving = false;
  Future<void> save(Future<void> Function() action) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await action();
    } catch (_) {
      if (mounted) inform(context, '外观设置未保存，请重试');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeProvider),
        size = ref.watch(movieCardSizeProvider);
    return PageFrame(
      title: '外观',
      maxWidth: SettingsMetrics.detailWidth,
      child: SettingsBody(
        children: [
          SettingsGroup(
            title: '主题',
            children: [
              for (final (mode, label, icon) in [
                (ThemeMode.system, '跟随系统', FLucideIcons.monitor),
                (ThemeMode.light, '浅色', FLucideIcons.sun),
                (ThemeMode.dark, '深色', FLucideIcons.moon),
              ])
                SettingsRow(
                  title: label,
                  icon: icon,
                  trailing: Semantics(
                    selected: theme == mode,
                    child: Icon(
                      theme == mode
                          ? FLucideIcons.circleDot
                          : FLucideIcons.circle,
                      size: 20,
                      color: theme == mode
                          ? context.theme.colors.primary
                          : context.theme.colors.mutedForeground,
                    ),
                  ),
                  onTap: saving
                      ? null
                      : () => save(
                          () => ref.read(themeProvider.notifier).select(mode),
                        ),
                ),
            ],
          ),
          SettingsGroup(
            title: '影片卡片',
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    for (final (v, label) in [
                      (MovieCardSize.small, '紧凑'),
                      (MovieCardSize.medium, '标准'),
                      (MovieCardSize.large, '大图'),
                    ])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: OutlinedButton(
                            onPressed: saving
                                ? null
                                : () => save(
                                    () => ref
                                        .read(movieCardSizeProvider.notifier)
                                        .select(v),
                                  ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              foregroundColor: size == v
                                  ? context.theme.colors.primary
                                  : context.theme.colors.foreground,
                              backgroundColor: size == v
                                  ? context.theme.colors.primary.withValues(
                                      alpha: .08,
                                    )
                                  : null,
                              side: BorderSide(
                                color: size == v
                                    ? context.theme.colors.primary
                                    : context.theme.colors.border,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              label,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DirectorySettingsEntry extends ConsumerWidget {
  const _DirectorySettingsEntry({required this.builder});
  final Widget Function(String? value) builder;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.watch(localMediaProvider);
    return FutureBuilder<void>(
      future: repository.load(),
      builder: (context, _) => ListenableBuilder(
        listenable: repository,
        builder: (context, _) => builder(
          repository.loaded ? '${repository.directories.length} 个目录' : null,
        ),
      ),
    );
  }
}
