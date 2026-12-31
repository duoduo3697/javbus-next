import '../shared/widgets/feedback_session_boundary.dart';
import '../shared/widgets/app_feedback.dart';
import '../shared/data/movie_sources.dart';
import '../shared/widgets/movie_cards.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../shared/data/catalog.dart';

import '../features/forum/forum_page.dart';
import '../features/forum/forum_panes.dart';
import '../features/forum/post_entry.dart';
import '../features/forum/post_reader.dart';
import '../features/forum/site_post_repository.dart';
import '../features/forum/site_post_composer.dart';
import '../shared/data/forum_models.dart';
import '../features/library/library_page.dart';
import '../features/library/genre_movies_page.dart';
import '../features/library/detail_page.dart';
import '../features/profile/profile_page.dart';
import '../features/profile/favorites_page.dart';
import '../features/profile/settings_center.dart';
import '../features/profile/site_daily_check.dart';
import '../features/profile/site_message_pages.dart';
import '../features/auth/login_page.dart';
import '../features/profile/content_pages.dart';
import '../features/profile/space_page.dart';
import '../features/search/search_page.dart';
import '../shared/state/app_state.dart';
import '../shared/widgets/content_widgets.dart';
import 'theme.dart';
import 'scroll_behavior.dart';

class JNextApp extends ConsumerStatefulWidget {
  const JNextApp({super.key, this.initialLocation});
  final String? initialLocation;
  @override
  ConsumerState<JNextApp> createState() => _JNextAppState();
}

class _JNextAppState extends ConsumerState<JNextApp> {
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  late final GoRouter router = GoRouter(
    observers: [AppFeedbackObserver()],
    initialLocation:
        widget.initialLocation ??
        switch (ref.read(preferencesProvider).getString('mainEntry')) {
          '/forum' => '/forum',
          '/favorites' => '/favorites',
          '/me' => '/me',
          _ => '/',
        },
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _Shell(shell),
        branches: [
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(path: '/', builder: (_, _) => const LibraryPage()),
            ],
          ),
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(path: '/forum', builder: (_, _) => const ForumPage()),
            ],
          ),
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(
                path: '/favorites',
                builder: (_, _) => const FavoritesPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            observers: [AppFeedbackObserver()],
            routes: [
              GoRoute(path: '/me', builder: (_, _) => const ProfilePage()),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/me/local-media',
        builder: (_, _) => const SettingsCenter(section: 'local-media'),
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
      GoRoute(path: '/me/login', builder: (_, _) => const SiteLoginPage()),
      GoRoute(
        path: '/me/supplement',
        builder: (_, _) => const SettingsCenter(section: 'supplement'),
      ),
      GoRoute(
        path: '/me/account',
        builder: (_, _) => const SettingsCenter(section: 'account'),
      ),
      GoRoute(
        path: '/me/avatar',
        builder: (_, _) => const SettingsCenter(section: 'avatar'),
      ),
      GoRoute(
        path: '/me/edit',
        builder: (_, _) => const SettingsCenter(section: 'edit'),
      ),
      GoRoute(
        path: '/me/security',
        builder: (_, _) => const SettingsCenter(section: 'security'),
      ),
      GoRoute(
        path: '/me/privacy',
        builder: (_, _) => const SettingsCenter(section: 'privacy'),
      ),
      GoRoute(
        path: '/me/credits',
        builder: (_, _) => const SettingsCenter(section: 'credits'),
      ),
      GoRoute(
        path: '/me/permissions',
        builder: (_, _) => const SettingsCenter(section: 'permissions'),
      ),
      GoRoute(
        path: '/me/messages',
        builder: (_, _) => const SiteMessagesPage(),
      ),
      GoRoute(
        path: '/me/chat/:peer',
        builder: (_, s) => SiteChatPage(
          uid: s.pathParameters['peer']!.replaceFirst(
            RegExp(r'^javbus:user:'),
            '',
          ),
        ),
      ),
      GoRoute(path: '/me/content', builder: (_, _) => const MyContentPage()),
      GoRoute(path: '/me/drafts', builder: (_, _) => const DraftsPage()),
      GoRoute(
        path: '/me/history',
        builder: (_, _) => const SettingsCenter(section: 'history'),
      ),
      GoRoute(
        path: '/me/cache',
        builder: (_, _) => const SettingsCenter(section: 'cache'),
      ),
      GoRoute(
        path: '/me/links',
        builder: (_, _) => const SettingsCenter(section: 'links'),
      ),
      GoRoute(
        path: '/me/about',
        builder: (_, _) => const SettingsCenter(section: 'about'),
      ),
      GoRoute(
        path: '/space/:id',
        builder: (_, s) => SpacePage(id: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/space/:id/details',
        builder: (_, s) =>
            SpacePage(id: s.pathParameters['id']!, details: true),
      ),
      GoRoute(
        path: '/forum/suggestions',
        builder: (_, _) => const SuggestionsPage(),
      ),
      GoRoute(
        path: '/forum/compose/:board',
        builder: (_, state) => SitePostComposer(
          prepared: state.extra is SitePostForm
              ? state.extra as SitePostForm
              : null,
          board: ForumBoard.values.firstWhere(
            (b) => b.id.toString() == state.pathParameters['board'],
            orElse: () => ForumBoard.discussion,
          ),
        ),
      ),
      GoRoute(
        path: '/forum/draft/:tid',
        builder: (_, s) => SitePostComposer(
          draftId: s.pathParameters['tid']!,
          draftPage: s.extra is int ? s.extra as int : null,
        ),
      ),
      GoRoute(
        path: '/genre/:name',
        builder: (_, state) => GenreMoviesPage(
          filter: state.pathParameters['name']!,
          title: state.uri.queryParameters['title'],
        ),
      ),
      GoRoute(
        path: '/vendor/:id',
        builder: (_, state) => MovieCollectionPage(
          filter: state.pathParameters['id']!,
          title: state.uri.queryParameters['title'],
          emptyMessage: state.pathParameters['id']!.startsWith('javbus:series:')
              ? '该系列暂时没有影片'
              : '该厂商暂时没有影片',
        ),
      ),
      GoRoute(
        path: '/item/:id',
        builder: (_, state) => DetailPage(
          id: state.pathParameters['id']!,
          sources: state.extra is MovieSources
              ? state.extra as MovieSources
              : null,
        ),
      ),
      GoRoute(
        path: '/post/:id',
        builder: (_, state) => PostPage(
          summary: state.extra is CatalogItem
              ? state.extra as CatalogItem
              : null,
          id: state.pathParameters['id']!,
          replyId: state.uri.queryParameters['reply'],
          fromFavorites: state.uri.queryParameters['from'] == 'favorites',
          pageUrl: switch (int.tryParse(
            state.uri.queryParameters['page'] ?? '',
          )) {
            final int page when page > 0 => Uri.https(
              'www.javbus.com',
              '/forum/forum.php',
              {
                'mod': 'viewthread',
                'tid': state.pathParameters['id']!.split(':').last,
                'page': '$page',
                if (state.uri.queryParameters['author']
                    case final String author)
                  'authorid': author,
              },
            ),
            _ => null,
          },
        ),
      ),
      GoRoute(
        path: '/search',
        builder: (_, state) => SearchPage(
          initialMovieSource: switch (state.uri.queryParameters['source']) {
            'fc2' => MovieSource.fc2,
            'regular' => MovieSource.regular,
            _ => null,
          },
          initialQuery: state.uri.queryParameters['q'],
        ),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('页面不存在')),
      body: Center(
        child: FButton(
          onPress: () => context.go('/'),
          child: const Text('返回片源库'),
        ),
      ),
    ),
  );
  @override
  void dispose() {
    router.routerDelegate.removeListener(dismissAppFeedback);
    dismissAppFeedback();
    router.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    router.routerDelegate.addListener(dismissAppFeedback);
  }

  @override
  Widget build(BuildContext context) {
    // Start both tasks with the site session. Only their consumers need to
    // rebuild as the checks progress.
    ref.listen(siteDailyCheckProvider, (_, _) {});
    ref.listen(loginFavoriteSyncProvider, (_, _) {});
    return MaterialApp.router(
      title: 'JNext',
      scrollBehavior: appScrollBehavior,
      scaffoldMessengerKey: messengerKey,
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

class _Shell extends ConsumerWidget {
  const _Shell(this.shell);
  final StatefulNavigationShell shell;
  @override
  Widget build(BuildContext context, WidgetRef ref) => LayoutBuilder(
    builder: (context, bounds) {
      final split = AppLayout.useSplit(
        context,
        bounds.maxWidth - MediaQuery.paddingOf(context).horizontal,
      );
      final detailOnly =
          shell.currentIndex == 1 &&
          ref.watch(forumSelectionProvider(ref.watch(forumTabProvider))) !=
              null &&
          !split;
      return ForumPaneLayout(
        split: split,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: SafeArea(bottom: false, child: shell),
          bottomNavigationBar: detailOnly
              ? null
              : SafeArea(
                  top: false,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: context.theme.colors.border),
                      ),
                    ),
                    child: FBottomNavigationBar(
                      index: shell.currentIndex < 2
                          ? shell.currentIndex
                          : shell.currentIndex + 1,
                      onChange: (index) async {
                        if (index == 2) {
                          await choosePostBoard(context, ref);
                          return;
                        }
                        if (index > 2) index--;
                        shell.goBranch(index);
                        try {
                          await ref
                              .read(preferencesProvider)
                              .setString(
                                'mainEntry',
                                ['/', '/forum', '/favorites', '/me'][index],
                              );
                        } catch (_) {
                          if (context.mounted) {
                            showAppFeedback(context, '主入口偏好未保存');
                          }
                        }
                      },
                      children: [
                        const FBottomNavigationBarItem(
                          icon: Icon(FLucideIcons.library),
                          label: Text('片源库'),
                        ),
                        const FBottomNavigationBarItem(
                          icon: Icon(FLucideIcons.messagesSquare),
                          label: Text('论坛'),
                        ),
                        const PostEntry(),
                        const FBottomNavigationBarItem(
                          icon: Icon(Icons.favorite_border),
                          label: Text('收藏'),
                        ),
                        const FBottomNavigationBarItem(
                          icon: Icon(FLucideIcons.userRound),
                          label: Text('我的'),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      );
    },
  );
}
