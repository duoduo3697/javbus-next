import 'dart:collection';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/features/local_media/local_media_page.dart';
import 'package:jnext/features/local_media/local_resume_banner.dart';
import 'package:jnext/features/profile/settings_pages.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'local_media_test.dart'
    show MediaPlatformFixture, root, video, other, movie;
import 'support.dart';

class _CountedFiles extends ListBase<LocalVideo> {
  _CountedFiles(this.files);
  final List<LocalVideo> files;
  int reads = 0;
  @override
  int get length => files.length;
  @override
  set length(int value) => throw UnsupportedError('read only');
  @override
  LocalVideo operator [](int index) {
    reads++;
    return files[index];
  }

  @override
  void operator []=(int index, LocalVideo value) =>
      throw UnsupportedError('read only');
}

class RecoveryPlatform extends MediaPlatformFixture {
  String? failure;
  final scanned = <String>[];
  @override
  Future<List<LocalVideo>> scan(MediaDirectory directory) async {
    scanned.add(directory.token);
    if (failure != null && directory.token == root.token) {
      throw PlatformException(code: failure!);
    }
    return super.scan(directory);
  }
}

Widget themed(Widget child, {bool dark = false}) {
  final theme = dark ? AppTheme.dark : AppTheme.light;
  return MaterialApp(
    theme: AppTheme.material(theme),
    localizationsDelegates: FLocalizations.localizationsDelegates,
    supportedLocales: FLocalizations.supportedLocales,
    builder: (_, child) => FTheme(data: theme, child: child!),
    home: Scaffold(body: child),
  );
}

void main() {
  test('recent file survives restart; completing another file does not remove it; legacy progress survives', () async {
    final store = MemoryStore();
    final media = LocalMediaRepository(store, MediaPlatformFixture());
    await media.savePosition(
      video,
      const Duration(seconds: 42),
      duration: const Duration(minutes: 2),
    );
    await media.savePosition(
      other,
      const Duration(seconds: 75),
      duration: const Duration(minutes: 3),
    );
    await media.savePosition(video, Duration.zero);
    final restored = LocalMediaRepository(store, MediaPlatformFixture());
    await restored.load();
    expect(restored.recent.value!.fileId, other.id);
    expect(restored.recent.value!.position, const Duration(seconds: 75));
    expect(restored.recent.value!.duration, const Duration(minutes: 3));
    expect(await restored.position(other), const Duration(seconds: 75));
    await restored.savePosition(other, Duration.zero);
    expect(restored.recent.value, isNull);
    await media.savePosition(video, const Duration(seconds: 8));
    store.failWrites = true;
    await expectLater(
      media.savePosition(other, const Duration(seconds: 9)),
      throwsStateError,
    );
    expect(media.recent.value!.fileId, video.id);
    media.dispose();
    restored.dispose();
  });

  test(
    'bad optional recent record cannot discard the file index or old progress',
    () async {
      final store = MemoryStore();
      final platform = MediaPlatformFixture()..files = [video];
      final media = LocalMediaRepository(store, platform);
      await media.add(root);
      await media.scan(root);
      store.values['local-media/recent-v1'] = '{bad';
      store.values['local-media/progress/${video.id}'] = '32000';
      final restored = LocalMediaRepository(store, platform);
      await restored.load();
      expect(restored.videos.single.id, video.id);
      expect(restored.recent.value, isNull);
      expect(await restored.position(video), const Duration(seconds: 32));
      media.dispose();
      restored.dispose();
    },
  );

  for (final size in [
    const Size(360, 700),
    const Size(800, 360),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'resume entry keeps the exact file and hides other account metadata at $size dark=$dark',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final media = LocalMediaRepository(
            MemoryStore(),
            MediaPlatformFixture(),
          );
          await media.savePosition(
            other,
            const Duration(minutes: 42, seconds: 16),
            duration: const Duration(hours: 2),
          );
          final bound = other.copy(bindings: {'javbus:user:one': movie.id});
          LocalVideo? chosen;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [localMediaProvider.overrideWithValue(media)],
              child: themed(
                LocalResumeBanner(
                  files: [video, bound],
                  metadata: {movie.id: movie},
                  owner: null,
                  onPlay: (file) => chosen = file,
                ),
                dark: dark,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('继续播放'), findsOneWidget);
          expect(find.text('已播 42:16'), findsOneWidget);
          final playSize = tester.getSize(find.byTooltip('继续播放 ${other.name}'));
          expect(playSize.width, greaterThanOrEqualTo(48));
          expect(playSize.height, greaterThanOrEqualTo(48));
          expect(find.text(movie.title), findsNothing);
          await tester.tap(find.byTooltip('继续播放 ${other.name}'));
          expect(chosen!.id, other.id);
          await media.savePosition(other, Duration.zero);
          await tester.pumpAndSettle();
          expect(find.text('继续播放'), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          media.dispose();
        },
      );
    }
  }

  testWidgets(
    'directory totals use one pass per index and refresh after rescan and removal',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final platform = RecoveryPlatform();
      final store = MemoryStore();
      final media = LocalMediaRepository(store, platform);
      const second = MediaDirectory('shizuku:other', '影片');
      const empty = MediaDirectory('tree:empty', '空目录');
      for (final directory in [root, second, empty]) {
        await media.add(directory);
      }
      LocalVideo photo(MediaDirectory directory) => LocalVideo(
        directory: directory.token,
        file: 'photo',
        name: 'photo.JPG',
        parent: '',
        bytes: 10,
      );
      platform.files = [video, photo(root)];
      await media.scan(root);
      platform.files = [photo(second)];
      await media.scan(second);
      final videos = _CountedFiles(media.videos);
      final images = _CountedFiles(media.images);
      media.videos = videos;
      media.images = images;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(store),
            localMediaProvider.overrideWithValue(media),
            localMediaOwnerProvider.overrideWithValue(null),
          ],
          child: themed(const LocalMediaPage(management: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 个视频文件 · 1 张图片'), findsOneWidget);
      expect(find.text('Shizuku · 0 个视频文件 · 1 张图片'), findsOneWidget);
      expect(find.text('0 个视频文件 · 0 张图片'), findsOneWidget);
      expect((videos.reads, images.reads), (1, 2));

      platform.failure = 'media_permission';
      await expectLater(media.scan(root), throwsA(isA<PlatformException>()));
      await tester.pumpAndSettle();
      expect(find.text('1 个视频文件 · 1 张图片'), findsOneWidget);
      expect((videos.reads, images.reads), (1, 2));
      platform.failure = null;
      platform.files = [video, other];
      await tester.tap(find.text('重试此目录'));
      await tester.pumpAndSettle();
      // A missing file remains in the index until explicitly removed.
      expect(find.text('2 个视频文件 · 1 张图片'), findsOneWidget);
      await media.removeMissing({photo(root).id});
      await tester.pumpAndSettle();
      expect(find.text('2 个视频文件 · 0 张图片'), findsOneWidget);
      expect(find.text('Shizuku · 0 个视频文件 · 1 张图片'), findsOneWidget);
      await tester.tap(find.text('Shizuku · 0 个视频文件 · 1 张图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();
      expect(platform.forgotten, [second.token]);
      expect(find.textContaining('Shizuku'), findsNothing);
      expect(find.text('2 个视频文件 · 0 张图片'), findsOneWidget);
    },
  );

  testWidgets(
    'directory retry preserves records and rescans only the named directory',
    (tester) async {
      SharedPreferences.setMockInitialValues({'movieCardGestureHint': true});
      final prefs = await SharedPreferences.getInstance();
      final store = MemoryStore();
      final platform = RecoveryPlatform()..files = [video];
      final media = LocalMediaRepository(store, platform);
      await media.add(root);
      await media.scan(root);
      await media.add(const MediaDirectory('tree:other', '其他'));
      platform.failure = 'media_permission';
      await expectLater(media.scan(root), throwsA(isA<PlatformException>()));
      expect(media.videos.single.available, true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(store),
            localMediaProvider.overrideWithValue(media),
            localMediaOwnerProvider.overrideWithValue(null),
          ],
          child: themed(const LocalMediaPage(management: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('目录授权已失效'), findsOneWidget);
      expect(find.text('重新选择目录'), findsOneWidget);
      platform.failure = null;
      platform.scanned.clear();
      await tester.tap(find.text('重试此目录'));
      await tester.pumpAndSettle();
      expect(platform.scanned, [root.token]);
      expect(media.issues, isEmpty);
      expect(media.videos.single.available, true);
      expect(platform.forgotten, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'history shows only real floor numbers and refreshes the label after returning',
    (tester) async {
      final store = MemoryStore();
      const ids = ['javbus:post:101', 'javbus:post:102'];
      final posts = [
        for (final id in ids)
          CatalogItem(
            id: id,
            kind: ContentKind.post,
            title: '虚构主题 $id',
            subtitle: '作者',
            body: '',
          ),
      ];
      for (final post in posts) {
        await store.visit(post.id, 'post', summary: post);
      }
      store.values['forum-reading/${ids[0]}'] = jsonEncode({
        'pid': '999',
        'floor': 36,
      });
      store.values['forum-reading/${ids[1]}'] = jsonEncode({
        'pid': '888',
        'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=102&page=3',
      });
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: HistoryList(kind: 'post')),
          ),
          GoRoute(
            path: '/post/:id',
            builder: (context, state) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  await store.writeRecord(
                    'forum-reading/${ids[0]}',
                    jsonEncode({'pid': '1000', 'floor': 40}),
                  );
                  if (context.mounted) context.pop();
                },
                child: const Text('返回历史'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            historySummariesProvider('post').overrideWith(
              (ref) async => {for (final post in posts) post.id: post},
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: AppTheme.material(AppTheme.light),
            builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('读到 36 楼'), findsOneWidget);
      expect(find.textContaining('上次读到'), findsNothing);
      final title = tester.getRect(find.text(posts.first.title));
      final floor = tester.getRect(find.text('读到 36 楼'));
      expect(floor.right, greaterThan(title.right));
      expect(floor.top, greaterThan(title.bottom));
      expect(find.textContaining('888'), findsNothing);
      await tester.tap(find.text('读到 36 楼'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('返回历史'));
      await tester.pumpAndSettle();
      expect(find.text('读到 40 楼'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
