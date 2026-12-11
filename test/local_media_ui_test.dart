import 'package:flutter/services.dart';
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
    show MediaPlatformFixture, MatchingCatalog, root, video, other, movie;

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
      expect(find.text('查询失败，请重试'), findsOneWidget);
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
          expect(find.text('未匹配 · 1 个文件'), findsOneWidget);
          expect(find.textContaining('OTHER-456'), findsNothing);
          await tester.ensureVisible(find.text(video.name));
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
    expect(find.text('已匹配 · 1 部影片'), findsOneWidget);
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
