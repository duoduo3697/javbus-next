import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/feedback_session_boundary.dart';
import '../local_media/local_media_page.dart';
import '../local_media/local_media_tab.dart';
import '../../shared/widgets/movie_cards.dart';

import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show SliverConstraints;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/scroll_behavior.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/local_data_revision.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../auth/auth_repository.dart';
import '../auth/login_page.dart';
import '../profile/profile_widgets.dart';
import '../profile/settings_pages.dart';
import '../profile/settings_center.dart';
import '../profile/appearance_menu.dart';
import '../update/update_about_page.dart';
import 'guest_library.dart';
import '../../shared/data/catalog.dart';
import '../javdb/supplement_page.dart';
import '../javdb/supplement_state.dart';
import '../javdb/supplement_widgets.dart';
import '../javdb/supplement_access.dart';
import '../library/detail_page.dart';
import '../library/library_page.dart';
import '../search/search_page.dart';

part 'guest_browse.dart';
part 'guest_detail.dart';
part 'guest_profile.dart';

class GuestApp extends ConsumerStatefulWidget {
  const GuestApp({super.key});
  @override
  ConsumerState<GuestApp> createState() => _GuestAppState();
}

class _GuestAppState extends ConsumerState<GuestApp> {
  final messenger = GlobalKey<ScaffoldMessengerState>();
  @override
  void initState() {
    super.initState();
    router.routerDelegate.addListener(dismissAppFeedback);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = ref.read(authRepositoryProvider);
      if (auth?.status != null && !auth!.verified) {
        final target = router.routerDelegate.navigatorKey.currentContext;
        if (target != null) {
          showAppFeedback(target, '${auth.status}，已进入访客影视');
        }
      }
    });
  }

  late final library = GuestLibrary(ref.read(localStoreProvider))..load();
  late final router = GoRouter(
    initialLocation: switch (ref
        .read(preferencesProvider)
        .getString('cinema/main-entry')) {
      '/discover' => '/discover',
      '/favorites' => '/favorites',
      '/me' => '/me',
      _ => '/',
    },
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => _GuestShell(shell: shell, library: library),
        branches: [
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(path: '/', builder: (_, _) => _GuestHome(library)),
            ],
          ),
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(
                path: '/discover',
                builder: (_, _) => _GuestDiscovery(library),
              ),
            ],
          ),
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(
                path: '/favorites',
                builder: (_, _) => _GuestSaved(library, kind: 'favorites'),
              ),
            ],
          ),
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(path: '/me', builder: (_, _) => _GuestMe(library)),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/movie/:id',
        builder: (_, s) => _GuestDetail(library, s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/person/:id',
        builder: (_, s) => _GuestPersonPage(library, s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/collection/:id',
        builder: (_, s) =>
            _GuestCollectionPage(library, s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/genre/:name',
        builder: (_, s) => s.pathParameters['name']!.startsWith('javdb:')
            ? SupplementAccess(
                child: MovieCollectionPage(
                  filter: s.pathParameters['name']!,
                  title: s.uri.queryParameters['title'],
                ),
              )
            : _GuestGenre(library, s.pathParameters['name']!),
      ),
      GoRoute(path: '/search', builder: (_, _) => _GuestSearch(library)),
      GoRoute(
        path: '/me/local-media',
        builder: (_, _) => const LocalMediaPage(management: true),
      ),
      GoRoute(path: '/me/settings', builder: (_, _) => const SettingsCenter()),
      GoRoute(
        path: '/me/backup',
        builder: (_, _) => const SettingsCenter(section: 'backup'),
      ),
      GoRoute(
        path: '/me/appearance',
        builder: (_, _) => const SettingsCenter(section: 'appearance'),
      ),
      GoRoute(
        path: '/me/links',
        builder: (_, _) => const SettingsCenter(section: 'links'),
      ),
      GoRoute(path: '/me/login', builder: (_, _) => const SiteLoginPage()),
      GoRoute(
        path: '/me/supplement',
        builder: (_, _) => const SupplementPage(),
      ),
      GoRoute(
        path: '/fc2',
        builder: (_, _) => const SupplementAccess(child: Fc2Page()),
      ),
      GoRoute(
        path: '/search/online',
        builder: (_, _) => const SupplementAccess(
          child: SearchPage(initialMovieSource: MovieSource.fc2, fc2Only: true),
        ),
      ),
      GoRoute(
        path: '/item/:id',
        builder: (_, s) => SupplementAccess(
          allowed: isSupplementCatalogId(s.pathParameters['id']!),
          child: DetailPage(id: s.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/vendor/:id',
        builder: (_, s) => SupplementAccess(
          allowed: RegExp(r'^javdb:(maker|series):[A-Za-z0-9_-]+(?::[0-4])?$')
              .hasMatch(s.pathParameters['id']!),
          child: MovieCollectionPage(
            filter: s.pathParameters['id']!,
            title: s.uri.queryParameters['title'],
          ),
        ),
      ),
      GoRoute(
        path: '/me/ratings',
        builder: (_, _) => _GuestSaved(library, kind: 'ratings'),
      ),
      GoRoute(
        path: '/me/notes',
        builder: (_, _) => _GuestSaved(library, kind: 'notes'),
      ),
      GoRoute(
        path: '/me/history',
        builder: (_, _) => _GuestSaved(library, kind: 'history'),
      ),
      GoRoute(path: '/me/data', builder: (_, _) => _GuestData(library)),
      GoRoute(path: '/me/cache', builder: (_, _) => const CachePage()),
      GoRoute(path: '/me/about', builder: (_, _) => const UpdateAboutPage()),
    ],
    errorBuilder: (context, _) => PageFrame(
      title: '访问页面',
      child: Center(
        child: StatusView(
          message: '此页面需要有效登录',
          action: '返回影视',
          onAction: () => context.go('/'),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    router.routerDelegate.removeListener(dismissAppFeedback);
    dismissAppFeedback();
    router.dispose();
    library.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(localDataRevisionProvider, (_, _) {
      unawaited(library.load());
    });
    return MaterialApp.router(
      title: 'JNext',
      scrollBehavior: appScrollBehavior,
      scaffoldMessengerKey: messenger,
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: FLocalizations.localizationsDelegates,
      supportedLocales: FLocalizations.supportedLocales,
      theme: AppTheme.material(AppTheme.light),
      darkTheme: AppTheme.material(AppTheme.dark),
      themeMode: ref.watch(themeProvider),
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
            child: FeedbackSessionBoundary(
              child: MovieCardGestures(child: child!),
            ),
          ),
        );
      },
    );
  }
}

class _GuestShell extends ConsumerWidget {
  const _GuestShell({required this.shell, required this.library});
  final StatefulNavigationShell shell;
  final GuestLibrary library;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: ListenableBuilder(
      listenable: library,
      builder: (_, _) => library.catalog != null
          ? shell
          : SafeArea(
              child: Center(
                child: library.loading
                    ? const CircularProgressIndicator()
                    : StatusView(
                        message: '本地资料读取失败，原有记录仍保留',
                        action: '重试',
                        onAction: library.load,
                      ),
              ),
            ),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.theme.colors.border)),
        ),
        child: FBottomNavigationBar(
          index: shell.currentIndex,
          onChange: (index) async {
            shell.goBranch(index);
            try {
              await ref
                  .read(preferencesProvider)
                  .setString(
                    'cinema/main-entry',
                    ['/', '/discover', '/favorites', '/me'][index],
                  );
            } catch (_) {
              if (context.mounted) inform(context, '浏览位置未保存');
            }
          },
          children: const [
            FBottomNavigationBarItem(
              icon: Icon(FLucideIcons.film),
              label: Text('影视'),
            ),
            FBottomNavigationBarItem(
              icon: Icon(FLucideIcons.compass),
              label: Text('发现'),
            ),
            FBottomNavigationBarItem(
              icon: Icon(Icons.favorite_border),
              label: Text('收藏'),
            ),
            FBottomNavigationBarItem(
              icon: Icon(FLucideIcons.userRound),
              label: Text('我的'),
            ),
          ],
        ),
      ),
    ),
  );
}
