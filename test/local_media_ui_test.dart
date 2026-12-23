import 'package:flutter/services.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/features/local_media/local_media_tab.dart';

import 'local_media_categories_test.dart' show indexed, file;
import 'unified_search_test.dart' show film, SearchLanes;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/local_media/local_media_page.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/features/local_media/local_player_page.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'local_media_test.dart'
    show
        TestMediaBindings,
        MediaPlatformFixture,
        MatchingCatalog,
        root,
        video,
        other,
        movie;

import 'package:jnext/shared/data/catalog.dart';

import 'support.dart';

class UnreadableMediaFixture extends MediaPlatformFixture {
  @override
  Future<({String uri, String lease})> open(LocalVideo video) async =>
      throw PlatformException(code: 'revoked', message: '目录授权已失效，请重新选择');
}

class CachedFilmCatalog extends TestCatalogRepository {
  @override
  CatalogItem? find(String id) => id == movie.id ? movie : null;
}

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'movieCardGestureHint': true});
    prefs = await SharedPreferences.getInstance();
  });
  testWidgets(
    'three-way menu remembers its choice and falls back when supplement is hidden',
    (tester) async {
      await prefs.setString('localFilms.scope', 'anime');
      var expanded = true;
      late LocalFilmFilter filter;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.material(AppTheme.light),
          localizationsDelegates: FLocalizations.localizationsDelegates,
          supportedLocales: FLocalizations.supportedLocales,
          builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
          home: DefaultTabController(
            length: 2,
            child: Builder(
              builder: (context) {
                final tabs = DefaultTabController.of(context);
                filter = LocalFilmFilter(
                  tabs,
                  index: 1,
                  preferences: prefs,
                  expanded: () => expanded,
                );
                return Scaffold(
                  appBar: AppBar(
                    bottom: TabBar(
                      controller: tabs,
                      onTap: filter.onTap,
                      tabs: [
                        const Tab(text: '其他'),
                        filter.tab,
                      ],
                    ),
                  ),
                  body: const TabBarView(children: [SizedBox(), SizedBox()]),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('本地'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地'));
      await tester.pumpAndSettle();
      expect(filter.source, MovieSource.regular);
      expect(find.text('动漫'), findsNothing);
      for (final label in ['有码', 'FC2', '未匹配影片']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('已匹配影片'), findsNothing);
      await tester.tap(find.text('FC2'));
      await tester.pumpAndSettle();
      expect(filter.source, MovieSource.fc2);
      await tester.tap(find.text('其他'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地'));
      await tester.pumpAndSettle();
      expect(filter.source, MovieSource.fc2);
      expect(prefs.getString('localFilms.scope'), 'fc2');
      expanded = false;
      expect(filter.source, isNull);
      await tester.tap(find.text('本地'));
      await tester.pumpAndSettle();
      expect(find.text('已匹配影片'), findsOneWidget);
      expect(find.text('未匹配影片'), findsOneWidget);
      expect(find.text('FC2'), findsNothing);
      await tester.tap(find.text('未匹配影片'));
      await tester.pumpAndSettle();
      expect(filter.pending, isTrue);
      expanded = true;
      expect(filter.pending, isTrue);
      filter.dispose();
    },
  );
  for (final size in [
    const Size(360, 640),
    const Size(800, 360),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'matched categories preserve old bindings at $size dark=$dark',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final files = [
            video,
            file('FC2-1234567.mp4', 'fc'),
            file('QNB-M174.mp4', 'anime'),
            file('OLD-001.mp4', 'old'),
          ];
          final media = await indexed(files);
          final fc = film('javdb:movie:fc', 'FC2-1234567', MovieSource.fc2);
          final anime = film(
            'javdb:movie:anime',
            'QNB-M174',
            MovieSource.anime,
          );
          await media.bind(
            files[0].id,
            'javbus:user:one',
            movie.id,
            summary: movie,
          );
          await media.bind(files[1].id, 'javbus:user:one', fc.id, summary: fc);
          await media.bind(
            files[2].id,
            'javbus:user:one',
            anime.id,
            summary: anime,
          );
          await media.bind(files[3].id, 'javbus:user:one', 'javdb:movie:old');
          final theme = dark ? AppTheme.dark : AppTheme.light;
          Future<void> mount(
            MovieSource? source, {
            bool expanded = true,
          }) async {
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  preferencesProvider.overrideWithValue(prefs),
                  localMediaProvider.overrideWithValue(media),
                  localMediaOwnerProvider.overrideWithValue('javbus:user:one'),
                  supplementAvailableProvider.overrideWithValue(expanded),
                  catalogProvider.overrideWithValue(TestCatalogRepository()),
                ],
                child: MaterialApp(
                  theme: AppTheme.material(theme),
                  builder: (_, child) => FTheme(data: theme, child: child!),
                  home: Scaffold(body: LocalMediaPage(source: source)),
                ),
              ),
            );
            await tester.pumpAndSettle();
          }

          await mount(MovieSource.fc2);
          expect(find.byType(MovieCard), findsOneWidget);
          expect(
            tester.getSize(find.byType(CustomScrollView).first).width,
            size.width,
          );
          if (size.shortestSide >= 600) {
            expect(
              tester.getSize(find.byType(MovieCard)).width,
              closeTo(180 * 1.3, .1),
            );
          }
          expect(find.text('FC2 · 1 部影片'), findsOneWidget);
          expect(find.text('QNB-M174'), findsNothing);
          await mount(MovieSource.anime);
          expect(find.byType(MovieCard), findsNothing);
          expect(
            media.matches['javbus:user:one']![anime.id]!.movieSource,
            MovieSource.anime,
          );
          await mount(MovieSource.regular);
          expect(find.byType(MovieCard), findsNWidgets(2));
          expect(find.text('部分影片分类待确认，扫描匹配后更新'), findsOneWidget);
          await mount(MovieSource.fc2, expanded: false);
          // Scrolling viewport may build only a subset; total remains all four.
          expect(find.text('已匹配影片 · 3 部影片'), findsOneWidget);
          expect(
            media.videos.where((v) => v.bindings.isNotEmpty),
            hasLength(4),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  for (final matched in [false, true]) {
    testWidgets(
      'missing card can be removed without deleting available files matched=$matched',
      (tester) async {
        final store = MemoryStore();
        final platform = MediaPlatformFixture()..files = [video, other];
        final media = LocalMediaRepository(store, platform);
        await media.add(root);
        await media.scan(root);
        if (matched) {
          for (final file in media.videos) {
            await media.bind(file.id, 'javbus:user:one', movie.id);
          }
        }
        platform.files = matched ? [other] : [];
        await media.scan(root);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localStoreProvider.overrideWithValue(store),
              localMediaProvider.overrideWithValue(media),
              preferencesProvider.overrideWithValue(prefs),
              localMediaOwnerProvider.overrideWithValue('javbus:user:one'),
              catalogProvider.overrideWithValue(CachedFilmCatalog()),
            ],
            child: MaterialApp(
              theme: AppTheme.material(AppTheme.light),
              localizationsDelegates: FLocalizations.localizationsDelegates,
              supportedLocales: FLocalizations.supportedLocales,
              builder: (_, child) =>
                  FTheme(data: AppTheme.light, child: child!),
              home: Scaffold(body: LocalMediaPage(pendingOnly: !matched)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('管理本地文件').first);
        await tester.tap(find.byTooltip('管理本地文件').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('移除失效记录'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移除').last);
        await tester.pumpAndSettle();
        expect(media.videos.map((v) => v.id), [other.id]);
        expect(platform.forgotten, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('player covers the app shell and returns to its local library', (
    tester,
  ) async {
    final platform = UnreadableMediaFixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMediaPlatformProvider.overrideWithValue(platform),
          localMediaProvider.overrideWithValue(
            LocalMediaRepository(MemoryStore(), platform),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            bottomNavigationBar: const Text('主导航'),
            body: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (context) => TextButton(
                  onPressed: () => playLocalVideo(context, video),
                  child: const Text('本地影片'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('本地影片'));
    await tester.pumpAndSettle();
    expect(find.byType(LocalPlayerPage), findsOneWidget);
    expect(find.text('主导航'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('主导航'), findsOneWidget);
    expect(find.text('本地影片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'failed matching search is not reported as an empty successful result',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogProvider.overrideWithValue(MatchingCatalog()..fail = true),
            localMediaOwnerProvider.overrideWithValue('javbus:user:one'),
          ],
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
            home: const LocalMovieMatchPage(
              owner: 'javbus:user:one',
              keyword: 'DEMO-123',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索影片'));
      await tester.pumpAndSettle();
      expect(find.text('部分查询未完成，已有结果保留。'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('没有找到影片，请调整关键词。'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [
    const Size(360, 640),
    const Size(800, 360),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'local files and guest isolation fit $size dark=$dark at large font',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final store = MemoryStore();
          final platform = MediaPlatformFixture()..files = [video];
          final media = LocalMediaRepository(store, platform);
          await media.add(root);
          await media.scan(root);
          await media.bind(
            video.id,
            'javbus:user:other',
            'javbus:movie:OTHER-456',
          );
          final theme = dark ? AppTheme.dark : AppTheme.light;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                localStoreProvider.overrideWithValue(store),
                localMediaProvider.overrideWithValue(media),
                preferencesProvider.overrideWithValue(prefs),
                localMediaOwnerProvider.overrideWithValue(null),
              ],
              child: MaterialApp(
                theme: AppTheme.material(theme),
                localizationsDelegates: FLocalizations.localizationsDelegates,
                supportedLocales: FLocalizations.supportedLocales,
                builder: (_, child) => FTheme(data: theme, child: child!),
                home: const Scaffold(body: LocalMediaPage(pendingOnly: true)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(MovieCard), findsOneWidget);
          expect(find.text('未匹配影片 · 1 个文件'), findsOneWidget);
          expect(
            tester.getSize(find.byType(CustomScrollView).first).width,
            size.width,
          );
          if (size.shortestSide >= 600) {
            expect(
              tester.getSize(find.byType(MovieCard)).width,
              closeTo(180 * 1.3, .1),
            );
          }
          expect(find.textContaining('OTHER-456'), findsNothing);
          await tester.ensureVisible(find.text(video.name));
          await tester.ensureVisible(find.byTooltip('管理本地文件').first);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('管理本地文件').first);
          await tester.pumpAndSettle();
          expect(find.text('本地播放'), findsOneWidget);
          expect(find.text('修改关联'), findsNothing);
          expect(find.text('影片详情'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets('revoked directory opens a recoverable playback error', (
    tester,
  ) async {
    final store = MemoryStore();
    final platform = UnreadableMediaFixture()..files = [video];
    final media = LocalMediaRepository(store, platform);
    await media.add(root);
    await media.scan(root);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          localMediaProvider.overrideWithValue(media),
          preferencesProvider.overrideWithValue(prefs),
          localMediaPlatformProvider.overrideWithValue(platform),
          localMediaOwnerProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          theme: AppTheme.material(AppTheme.light),
          builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
          home: const Scaffold(body: LocalMediaPage(pendingOnly: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(video.name));
    await tester.pumpAndSettle();
    expect(find.text('目录授权已失效，请重新选择'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'manual merged search persists the selected DB category without changing account ownership',
    (tester) async {
      final media = await indexed([video]);
      final anime = film('javdb:movie:manual', 'DEMO-123', MovieSource.regular);
      final repo = SearchLanes(
        (q, p, u) async => q.filter == 'javdb:search:0'
            ? ContentPage([anime], null)
            : const ContentPage([], null),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localMediaProvider.overrideWithValue(media),
            localMediaOwnerProvider.overrideWithValue('javbus:user:one'),
            supplementAvailableProvider.overrideWithValue(true),
            catalogProvider.overrideWithValue(repo),
            preferencesProvider.overrideWithValue(prefs),
          ],
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            localizationsDelegates: FLocalizations.localizationsDelegates,
            supportedLocales: FLocalizations.supportedLocales,
            builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
            home: const Scaffold(body: LocalMediaPage(pendingOnly: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('管理本地文件').first);
      await tester.tap(find.byTooltip('管理本地文件').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动匹配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索影片'));
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(3));
      await tester.tap(find.text(anime.title));
      await tester.pumpAndSettle();
      expect(media.forMovie('javbus:user:one', anime.id), hasLength(1));
      expect(
        media.matches['javbus:user:one']![anime.id]!.movieSource,
        MovieSource.regular,
      );
      expect(media.matches['javdb:user:one'], isNull);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'manual search binds the selected movie to only the verified account',
    (tester) async {
      final store = MemoryStore();
      final platform = MediaPlatformFixture()..files = [video];
      final media = LocalMediaRepository(store, platform);
      await media.add(root);
      await media.scan(root);
      final catalog = MatchingCatalog()
        ..page = const ContentPage([movie], null);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            localMediaProvider.overrideWithValue(media),
            preferencesProvider.overrideWithValue(prefs),
            catalogProvider.overrideWithValue(catalog),
            localMediaOwnerProvider.overrideWithValue('javbus:user:one'),
          ],
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            localizationsDelegates: FLocalizations.localizationsDelegates,
            supportedLocales: FLocalizations.supportedLocales,
            builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
            home: const Scaffold(body: LocalMediaPage(pendingOnly: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('管理本地文件').first);
      await tester.tap(find.byTooltip('管理本地文件').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动匹配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索影片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(movie.title));
      await tester.pumpAndSettle();
      expect(media.forMovie('javbus:user:one', movie.id), hasLength(1));
      expect(media.forMovie('javbus:guest', movie.id), isEmpty);
      expect(catalog.requests, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('matched film card groups segments and offers file selection', (
    tester,
  ) async {
    final media = LocalMediaRepository(
      MemoryStore(),
      MediaPlatformFixture()..files = [video, other],
    );
    await media.add(root);
    await media.scan(root);
    for (final file in media.videos) {
      await media.bind(file.id, 'javbus:user:one', movie.id);
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogProvider.overrideWithValue(CachedFilmCatalog()),
          localMediaProvider.overrideWithValue(media),
          preferencesProvider.overrideWithValue(prefs),
          localMediaOwnerProvider.overrideWithValue('javbus:user:one'),
        ],
        child: MaterialApp(
          theme: AppTheme.material(AppTheme.dark),
          builder: (_, child) => FTheme(data: AppTheme.dark, child: child!),
          home: const Scaffold(body: LocalMediaPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MovieCard), findsOneWidget);
    expect(find.text('已匹配影片 · 1 部影片'), findsOneWidget);
    expect(find.text(movie.title), findsOneWidget);
    await tester.tap(find.text(movie.title));
    await tester.pumpAndSettle();
    expect(find.text(video.name), findsOneWidget);
    expect(find.text(other.name), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'matching form scrolls above a landscape keyboard with large text',
    (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final catalog = MatchingCatalog()
        ..page = const ContentPage([movie], null);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogProvider.overrideWithValue(catalog),
            localMediaOwnerProvider.overrideWithValue('javbus:user:one'),
          ],
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            localizationsDelegates: FLocalizations.localizationsDelegates,
            supportedLocales: FLocalizations.supportedLocales,
            builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
            home: const LocalMovieMatchPage(
              owner: 'javbus:user:one',
              keyword: 'DEMO-123',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('搜索影片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索影片'));
      await tester.pumpAndSettle();
      expect(catalog.requests, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
