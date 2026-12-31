import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/local_media/local_media_page.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';
import 'package:jnext/shared/widgets/image_retention.dart';
import 'package:jnext/shared/widgets/zoom_gallery.dart';

import 'image_decode_test.dart' show png;
import 'local_media_categories_test.dart' show indexed, file, owner;
import 'local_media_test.dart'
    show video, other, movie, root, MediaPlatformFixture, MatchingCatalog;
import 'support.dart';

class _Pictures extends MediaPlatformFixture {
  _Pictures(this.data);
  final Uint8List data;
  final release = Completer<void>();
  final reads = <String>[];
  int previews = 0;

  @override
  Future<Uint8List?> thumbnail(LocalVideo video) async {
    reads.add(video.file);
    await release.future;
    return Uint8List.fromList(data);
  }

  @override
  Future<Uint8List?> picture(LocalVideo image) async {
    if (++previews == 1) throw StateError('temporarily unavailable');
    return Uint8List.fromList(data);
  }
}

Future<void> capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('JNEXT_CAPTURE_GROUPS')) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('capture')),
    );
    final image = await render.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory('work/local-film-groups').create(recursive: true);
    await File('work/local-film-groups/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (const bool.fromEnvironment('JNEXT_CAPTURE_GROUPS')) {
      await (FontLoader('packages/forui_lucide/ForuiLucideIcons')..addFont(
            rootBundle.load('packages/forui_lucide/assets/lucide.ttf'),
          ))
          .load();
    }
    final path = Platform.environment['JNEXT_CAPTURE_FONT'];
    if (path != null) {
      final bytes = await File(path).readAsBytes();
      for (final family in ['Roboto', 'Ahem', 'packages/forui/Inter']) {
        await (FontLoader(
          family,
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    }
  });
  test('virtual membership persists, is exclusive and isolated; no platform file operations', () async {
    final store = MemoryStore();
    final media = await indexed([video, other], store);
    final original = media.videos.map((v) => v.toJson()).toList();
    await media.saveFilmGroup(owner, '  我的影片  ', {video.id});
    final id = media.groupsFor(owner).single.id;
    await expectLater(
      media.saveFilmGroup(owner, '重复', {video.id}),
      throwsStateError,
    );
    await media.saveFilmGroup(null, '设备分组', {video.id});
    await media.saveFilmGroup('javbus:user:two', '另一个账号', {other.id});
    await media.saveFilmGroup(owner, '新名称', {video.id, other.id}, id: id);
    final reopened = LocalMediaRepository(store, MediaPlatformFixture());
    await reopened.load();
    expect(reopened.groupsFor(owner).single.name, '新名称');
    expect(reopened.groupsFor(owner).single.files, {video.id, other.id});
    expect(reopened.groupsFor(null).single.name, '设备分组');
    expect(reopened.groupsFor('javbus:user:two').single.files, {other.id});
    expect(reopened.videos.map((v) => v.toJson()).toList(), original);
    await reopened.dissolveFilmGroup(owner, id);
    expect(reopened.groupsFor(owner), isEmpty);
    expect(reopened.groupsFor(null), hasLength(1));
    expect(reopened.videos.map((v) => v.toJson()).toList(), original);
  });
  test('matching retains groups and merges segmented films into a single owning group', () async {
    final media = await indexed([video, other]);
    await media.saveFilmGroup(owner, '第一组', {video.id});
    await media.saveFilmGroup(owner, '第二组', {other.id});
    await media.bind(video.id, owner, movie.id);
    await media.bind(other.id, owner, movie.id);
    expect(media.groupsFor(owner).single.name, '第一组');
    expect(media.groupsFor(owner).single.files, {video.id, other.id});
    await media.bind(other.id, owner, null);
    expect(media.groupsFor(owner).single.files, {video.id, other.id});
    final platform = media.platform as MediaPlatformFixture;
    platform.files = [];
    await media.scan(root);
    expect(media.groupsFor(owner).single.files, {video.id, other.id});
    await media.removeMissing({video.id});
    expect(media.groupsFor(owner).single.files, {other.id});
    await media.remove(root);
    expect(media.groupsFor(owner), isEmpty);
    expect(platform.forgotten, [root.token]);
  });
  test(
    'failed saves keep confirmed membership and queued writes recover',
    () async {
      final store = MemoryStore();
      final media = await indexed([video, other], store);
      await media.saveFilmGroup(owner, '原组', {video.id});
      final group = media.groupsFor(owner).single;
      store.failWrites = true;
      await expectLater(
        media.saveFilmGroup(owner, '新组名', {other.id}, id: group.id),
        throwsStateError,
      );
      expect(media.groupsFor(owner).single.name, '原组');
      expect(media.groupsFor(owner).single.files, {video.id});
      store.failWrites = false;
      await media.saveFilmGroup(owner, '恢复', {other.id}, id: group.id);
      expect(media.groupsFor(owner).single.files, {other.id});
    },
  );
  test('old index and malformed optional groups retain file records', () async {
    final store = MemoryStore();
    final media = await indexed([video, other], store);
    final key = 'local-media/index-v1';
    final data = jsonDecode(store.values[key]!) as Map<String, dynamic>;
    data.remove('filmGroups');
    store.values[key] = jsonEncode(data);
    final old = LocalMediaRepository(store, MediaPlatformFixture());
    await old.load();
    expect(old.groupsFor(owner), isEmpty);
    data['filmGroups'] = {
      owner: [
        null,
        {
          'id': 'one',
          'name': '有效',
          'files': [video.id, 3, 'missing'],
        },
        {
          'id': 'two',
          'name': '重复成员',
          'files': [video.id, other.id],
        },
      ],
    };
    store.values[key] = jsonEncode(data);
    final restored = LocalMediaRepository(store, MediaPlatformFixture());
    await restored.load();
    expect(restored.groupsFor(owner).map((g) => g.files), [
      {video.id},
      {other.id},
    ]);
    expect(restored.videos, hasLength(media.videos.length));
  });

  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'movieCardGestureHint': true});
    prefs = await SharedPreferences.getInstance();
  });
  Future<void> mount(
    WidgetTester tester,
    LocalMediaRepository media, {
    bool pending = true,
    bool pictures = false,
    bool dark = false,
    TestCatalogRepository? catalog,
    ValueNotifier<String?>? account,
  }) async {
    final theme = dark ? AppTheme.dark : AppTheme.light;
    final poster = (await rootBundle.load('assets/guest/posters/Q927919.webp'))
        .buffer
        .asUint8List();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMediaProvider.overrideWithValue(media),
          localMediaOwnerProvider.overrideWith((ref) {
            if (account == null) return owner;
            account.addListener(ref.invalidateSelf);
            ref.onDispose(() => account.removeListener(ref.invalidateSelf));
            return account.value;
          }),
          localStoreProvider.overrideWithValue(media.store),
          preferencesProvider.overrideWithValue(prefs),
          catalogProvider.overrideWithValue(catalog ?? TestCatalogRepository()),
          catalogMediaLoaderProvider.overrideWithValue(
            (_, _, _) async => poster,
          ),
          localMediaPlatformProvider.overrideWithValue(media.platform),
          if (media.platform is! _Pictures)
            localVideoThumbnailProvider.overrideWith((_, _) async => poster),
        ],
        child: MaterialApp(
          theme: AppTheme.material(theme),
          localizationsDelegates: FLocalizations.localizationsDelegates,
          supportedLocales: FLocalizations.supportedLocales,
          builder: (_, child) => FTheme(
            data: theme,
            child: RepaintBoundary(
              key: const ValueKey('capture'),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: LocalMediaPage(pendingOnly: pending, pictures: pictures),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tester.pumpAndSettle();
  }

  testWidgets(
    'fast picture scrolling abandons queued files and reuses warm tiles',
    (tester) async {
      final data = (await tester.runAsync(() => png(100, 100)))!;
      final platform = _Pictures(data)
        ..files = List.generate(240, (i) => file('photo-$i.png', 'file$i'));
      final media = LocalMediaRepository(MemoryStore(), platform);
      await media.add(root);
      await media.scan(root);
      await mount(tester, media, pictures: true);
      final state = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final position = state.position;
      final grid = find.byType(LocalMediaPage);
      final container = ProviderScope.containerOf(tester.element(grid));
      expect(platform.reads, hasLength(2));
      for (final t in [.3, .6, 1.0]) {
        position.jumpTo(position.maxScrollExtent * t);
        await tester.pumpAndSettle();
      }
      expect(platform.reads, hasLength(2));
      final tiles = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            (w.properties.label?.startsWith('photo-') ?? false),
        skipOffstage: false,
      );
      final count = tiles.evaluate().length;
      platform.release.complete();
      await tester.pumpAndSettle();
      expect(platform.reads.length, count + 2);
      expect(platform.reads, contains(media.images.last.file));
      expect(find.byType(Image), findsWidgets);
      final last = media.images.last.file;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();
      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(
        platform.reads.where((f) => f == media.images.first.file),
        hasLength(2),
      );
      container.read(imageRetentionProvider).clear();
      await tester.pumpAndSettle();
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(platform.reads.where((f) => f == last), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local preview retries, then releases its single-use bitmap on return',
    (tester) async {
      final data = (await tester.runAsync(() => png(300, 200)))!;
      final platform = _Pictures(data)..files = [file('photo.png', 'one')];
      platform.release.complete();
      final media = LocalMediaRepository(MemoryStore(), platform);
      await media.add(root);
      await media.scan(root);
      await mount(tester, media, pictures: true);
      await tester.tap(find.bySemanticsLabel('photo.png'));
      await tester.pumpAndSettle();
      expect(platform.previews, 1);
      await tester.tap(find.text('图片读取失败，点击重试'));
      // The viewer accepts a second tap to zoom.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(platform.previews, 2);
      expect(find.text('图片读取失败，点击重试'), findsNothing);
      final provider = tester
          .widget<Image>(
            find.descendant(
              of: find.byType(ZoomGallery),
              matching: find.byType(Image),
            ),
          )
          .image;
      final key = await provider.obtainKey(ImageConfiguration.empty);
      final cache = PaintingBinding.instance.imageCache;
      expect(cache.containsKey(key), isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(cache.containsKey(key), isFalse);
      expect(platform.previews, 2);
      expect(find.bySemanticsLabel('photo.png'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pictures without directories only offer directory management', (
    tester,
  ) async {
    final media = LocalMediaRepository(MemoryStore(), MediaPlatformFixture());
    await mount(tester, media, pictures: true);
    expect(find.text('尚未添加本地目录'), findsOneWidget);
    expect(find.text('目录管理'), findsOneWidget);
    expect(find.text('重新扫描'), findsNothing);
    expect(find.text('新建片单'), findsNothing);
  });

  testWidgets(
    'legacy video-only index can discover pictures from the empty grid and reopen them',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1180, 720);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = MemoryStore();
      await store.writeRecord(
        'local-media/index-v1',
        jsonEncode({
          'directories': [root.toJson()],
          'videos': [video.toJson()],
        }),
      );
      final photo = file('nested.JPG', 'sub/photo');
      final platform = MediaPlatformFixture()..files = [video, photo];
      final media = LocalMediaRepository(store, platform);
      final catalog = MatchingCatalog();
      await mount(tester, media, pictures: true, dark: true, catalog: catalog);
      expect(media.images, isEmpty);
      expect(find.text('尚未收录图片'), findsOneWidget);
      expect(find.text('图片 · 0 张'), findsNothing);
      await capture(tester, 'pictures-rescan');
      await tester.tap(find.text('重新扫描'));
      await tester.pumpAndSettle();
      expect(find.text('图片 · 1 张'), findsOneWidget);
      expect(find.text('重新扫描'), findsNothing);
      final reopened = LocalMediaRepository(store, platform);
      await reopened.load();
      expect(catalog.requests, 0);
      expect(reopened.images.single.file, photo.file);
      expect(reopened.videos.single.file, video.file);
    },
  );

  testWidgets(
    'picture scan failure offers one directory retry and never reports an empty folder',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final platform = MediaPlatformFixture()..fail = true;
      final media = LocalMediaRepository(MemoryStore(), platform);
      await media.add(root);
      final catalog = MatchingCatalog();
      await mount(tester, media, pictures: true, catalog: catalog);
      await tester.tap(find.text('重新扫描'));
      await tester.pumpAndSettle();
      expect(find.text('尚未收录图片'), findsNothing);
      expect(find.text('重新扫描'), findsNothing);
      expect(find.text('重试此目录'), findsOneWidget);
      await capture(tester, 'pictures-retry');
      platform
        ..fail = false
        ..files = [video, file('summer.webp', 'summer')];
      await tester.tap(find.text('重试此目录'));
      await tester.pumpAndSettle();
      expect(catalog.requests, 0);
      expect(find.text('重试此目录'), findsNothing);
      expect(find.text('图片 · 1 张'), findsOneWidget);
    },
  );

  test('image groups are local, exclusive, owner scoped and preserved on interrupted scans', () async {
    final store = MemoryStore();
    final photo = file('DEMO-123.JPG', 'photo');
    final media = await indexed([video, photo], store);
    expect(photo.codes, isEmpty);
    expect(media.videos.single.id, video.id);
    expect(media.images.single.id, photo.id);
    await media.saveFilmGroup(owner, '影片', {video.id});
    await media.saveFilmGroup(owner, '剧照', {photo.id}, pictures: true);
    await expectLater(
      media.saveFilmGroup(owner, '重复', {photo.id}, pictures: true),
      throwsStateError,
    );
    await expectLater(
      media.saveFilmGroup(owner, '混合', {video.id}, pictures: true),
      throwsStateError,
    );
    final platform = MediaPlatformFixture()..fail = true;
    final reopened = LocalMediaRepository(store, platform);
    await reopened.load();
    await expectLater(reopened.scan(root), throwsStateError);
    expect(reopened.groupsFor(owner).single.name, '影片');
    expect(reopened.groupsFor(owner, pictures: true).single.files, {photo.id});
    expect(reopened.groupsFor(null, pictures: true), isEmpty);
    expect(reopened.images.single.available, isTrue);
    platform.fail = false;
    await reopened.scan(root);
    expect(reopened.images.single.available, isFalse);
    await reopened.removeMissing({photo.id});
    expect(reopened.images, isEmpty);
    expect(reopened.groupsFor(owner, pictures: true), isEmpty);
    expect(reopened.groupsFor(owner), hasLength(1));
  });
  testWidgets(
    'local picture grid creates, renames, opens and dissolves a virtual image group',
    (tester) async {
      final media = await indexed([
        video,
        file('春日.png', 'a'),
        file('秋色.webp', 'b'),
      ]);
      await mount(tester, media, pictures: true);
      expect(find.text('图片 · 2 张'), findsOneWidget);
      await tester.tap(find.text('新建组'));
      await tester.pumpAndSettle();
      expect(find.text('选择图片'), findsOneWidget);
      expect(find.text(video.name), findsNothing);
      await tester.tap(find.text('春日.png'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('新建图片组'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '旅行');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('未分组 · 1 张'), findsOneWidget);
      await capture(tester, 'local-pictures');
      await tester.tap(find.byTooltip('管理图片组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '春游');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('春游'), findsOneWidget);
      await tester.tap(find.text('春游'));
      await tester.pumpAndSettle();
      expect(find.text('1 张'), findsOneWidget);
      await tester.tap(find.byTooltip('管理图片组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解散图片组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解散'));
      await tester.pumpAndSettle();
      expect(media.groupsFor(owner, pictures: true), isEmpty);
      expect(media.images, hasLength(2));
      expect(media.videos, hasLength(1));
    },
  );
  testWidgets(
    'scroll reuses local cards until grouping changes their actions',
    (tester) async {
      final files = [
        for (var i = 0; i < 80; i++) file('DEMO-$i.mp4', 'file-$i'),
      ];
      final media = await indexed(files);
      await mount(tester, media);
      final scroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      SliverGrid grid() => tester.widget(find.byType(SliverGrid).first);
      final initial = grid();
      for (var i = 1; i <= 30; i++) {
        scroll.jumpTo(i * 12);
        await tester.pump();
      }
      expect(grid(), same(initial));
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await media.saveFilmGroup(owner, '新片单', {files[0].id, files[1].id});
      await tester.pumpAndSettle();
      expect(grid().delegate.estimatedChildCount, files.length - 1);
      expect(find.text('片单 · 2 个文件'), findsOneWidget);
      await tester.tap(find.text('新片单'));
      await tester.pumpAndSettle();
      expect(find.text(files[0].name), findsOneWidget);
      expect(find.text(files[1].name), findsOneWidget);
      expect(find.text(files[2].name), findsNothing);
    },
  );

  testWidgets(
    'film groups preserve group order, visible member order and account scope',
    (tester) async {
      final account = ValueNotifier<String?>(owner);
      final files = [for (var i = 0; i < 6; i++) file('DEMO-00$i.mp4', 'f$i')];
      final media = await indexed(files);
      await media.saveFilmGroup(owner, '先建', {files[4].id, files[2].id});
      await media.saveFilmGroup(owner, '后建', {files[0].id});
      await media.saveFilmGroup('javbus:user:two', '其他账号', {files[3].id});
      await media.bind(files[5].id, owner, movie.id);
      await media.bind(files[4].id, owner, movie.id);
      await mount(tester, media, account: account);
      List<String> titles() => tester
          .widgetList<MovieCard>(find.byType(MovieCard))
          .map((card) => card.content.title)
          .toList();
      expect(titles(), ['先建', '后建', files[1].name, files[3].name]);
      expect(find.text('片单 · 1 个文件'), findsNWidgets(2));
      await media.bind(files[4].id, owner, null);
      await tester.pumpAndSettle();
      await tester.tap(find.text('先建'));
      await tester.pumpAndSettle();
      expect(titles(), [files[2].name, files[4].name]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      account.value = 'javbus:user:two';
      await tester.pumpAndSettle();
      expect(titles(), [
        '其他账号',
        for (final f in files)
          if (f != files[3]) f.name,
      ]);
    },
  );

  for (final pictures in [false, true]) {
    testWidgets(
      'picker keeps the grid and hidden choices, excludes newly owned files (pictures=$pictures)',
      (tester) async {
        final ext = pictures ? 'jpg' : 'mp4';
        final files = [
          for (var i = 0; i < 60; i++) file('Test-$i.$ext', 'f$i'),
        ];
        final media = await indexed(files);
        await mount(tester, media, pictures: pictures);
        await tester.tap(find.text(pictures ? '新建组' : '新建片单'));
        await tester.pumpAndSettle();
        final cards = find.byType(MovieCard);
        SliverGrid grid() => tester.widget(find.byType(SliverGrid));
        final initial = grid();
        final otherCard = tester.widget<MovieCard>(cards.at(1));
        await tester.tap(cards.first);
        await tester.pumpAndSettle();
        expect(tester.widget<MovieCard>(cards.first).selected, isTrue);
        expect(tester.widget<MovieCard>(cards.at(1)), same(otherCard));
        final position = Scrollable.of(tester.element(cards.first)).position;
        position.jumpTo(360);
        await tester.pump();
        expect(grid(), same(initial));
        position.jumpTo(0);
        await tester.pumpAndSettle();

        Future<void> search(String query) async {
          await tester.enterText(find.byType(TextField), query);
          await tester.pumpAndSettle();
        }

        await search('TEST-21.');
        expect(tester.widget<MovieCard>(cards).id, files[21].id);
        await tester.tap(cards);
        await tester.pumpAndSettle();
        await search('no match');
        expect(cards, findsNothing);
        expect(find.text('已选 2 项'), findsOneWidget);
        await media.saveFilmGroup(owner, '其他组', {
          files[0].id,
        }, pictures: pictures);
        await tester.pumpAndSettle();
        expect(find.text('已选 1 项'), findsOneWidget);
        await search('Test-0.');
        expect(tester.widget<MovieCard>(cards).enabled, isFalse);
        expect(tester.widget<MovieCard>(cards).selected, isFalse);
        expect(find.text('已在「其他组」'), findsOneWidget);
        await search('');
        expect(grid().delegate.estimatedChildCount, files.length);
        expect(tester.widget<MovieCard>(cards.first).id, files[1].id);
        await tester.tap(cards.first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('下一步'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '新组');
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        final groups = media.groupsFor(owner, pictures: pictures);
        expect(groups, hasLength(2));
        expect(groups.first.files, {files[0].id});
        expect(groups.last.files, {files[1].id, files[21].id});
      },
    );
  }

  testWidgets(
    'picker finds a film by its second file and selects all segments once',
    (tester) async {
      final media = await indexed([video, other]);
      await media.bind(video.id, owner, movie.id, summary: movie);
      await media.bind(other.id, owner, movie.id, summary: movie);
      await mount(tester, media, pending: false);
      await tester.tap(find.text('新建片单'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'cd2.mkv');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MovieCard));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '分段');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(media.groupsFor(owner).single.files, {video.id, other.id});
    },
  );

  testWidgets(
    'card selection creates a group, excludes owned items, opens and dissolves without file changes',
    (tester) async {
      final media = await indexed([video, other, file('第三部.mp4', 'third')]);
      await media.saveFilmGroup(owner, '已有组', {video.id});
      await mount(tester, media);
      await tester.tap(find.text('新建片单'));
      await tester.pumpAndSettle();
      expect(find.byType(MovieCard), findsNWidgets(3));
      expect(find.text('已在「已有组」'), findsOneWidget);
      final disabled = tester
          .widgetList<MovieCard>(find.byType(MovieCard))
          .where((v) => !v.enabled);
      expect(disabled, hasLength(1));
      await tester.tap(find.text(other.name));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), '新分组');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        media.groupsFor(owner),
        hasLength(2),
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join('|'),
      );
      expect(find.textContaining('片单 ·'), findsNWidgets(2));
      expect(find.text(other.name), findsNothing);
      await tester.tap(find.text('新分组'));
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsOneWidget);
      await tester.tap(find.byTooltip('管理片单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '新名称');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('新名称'), findsOneWidget);
      await tester.tap(find.byTooltip('管理片单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解散片单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解散'));
      await tester.pumpAndSettle();
      expect(media.groupsFor(owner), hasLength(1));
      expect(find.text(other.name), findsOneWidget);
      expect(media.videos, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'editing adds and removes members; last removal dissolves with confirmation',
    (tester) async {
      final media = await indexed([video, other]);
      await media.saveFilmGroup(owner, '单项组', {video.id});
      await mount(tester, media);
      await tester.tap(find.text('单项组'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理片单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑成员'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(other.name));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(media.groupsFor(owner).single.files, {video.id, other.id});
      for (var count = 2; count > 0; count--) {
        await tester.tap(find.byTooltip('管理本地文件').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('移出片单'));
        await tester.pumpAndSettle();
        if (count == 1) {
          expect(find.text('移出最后一个成员？'), findsOneWidget);
          await tester.tap(find.text('移出'));
          await tester.pumpAndSettle();
        }
      }
      expect(media.groupsFor(owner), isEmpty);
      expect(media.videos, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'selector hides previous account content immediately on account change',
    (tester) async {
      final account = ValueNotifier<String?>(owner);
      final media = await indexed([video, other]);
      await mount(tester, media, account: account);
      await tester.tap(find.text('新建片单'));
      await tester.pumpAndSettle();
      account.value = 'javbus:user:two';
      await tester.pumpAndSettle();
      expect(find.text('账号已切换，请返回后重新选择'), findsOneWidget);
      expect(find.byType(MovieCard), findsNothing);
      expect(find.text('下一步'), findsNothing);
      expect(media.groupsFor(owner), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'landscape search and naming remain usable above keyboard at large font',
    (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final media = await indexed([video, other]);
      await mount(tester, media);
      await tester.tap(find.text('新建片单'));
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getTopLeft(find.byType(MovieCard).first) + const Offset(24, 24),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await tester.enterText(find.byType(TextField), 'DEMO');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomRight(find.text('下一步')).dy,
        lessThanOrEqualTo(180),
      );
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '横屏分组');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('保存'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(media.groupsFor(owner).single.name, '横屏分组');
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(360, 800),
    const Size(800, 360),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      for (final pending in [false, true]) {
        testWidgets(
          'global group cards and picker fit $size dark=$dark pending=$pending',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.platformDispatcher.textScaleFactorTestValue = 1.3;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final media = await indexed([
              video,
              other,
              file('很长的影片文件名用于检查横竖屏和放大字体.mp4', 'third'),
            ]);
            if (!pending) {
              await media.bind(video.id, owner, movie.id, summary: movie);
              await media.bind(other.id, owner, 'javbus:movie:OTHER');
              await media.bind(
                media.videos.last.id,
                owner,
                'javbus:movie:THIRD',
              );
            }
            await media.saveFilmGroup(owner, '自定义片单的较长名称', {
              video.id,
              other.id,
            });
            await mount(tester, media, pending: pending, dark: dark);
            expect(find.textContaining('片单 ·'), findsOneWidget);
            expect(find.byType(MovieCard), findsNWidgets(2));
            await capture(
              tester,
              '${size.width.toInt()}-${size.height.toInt()}-$dark-$pending-home',
            );
            await tester.tap(find.text('新建片单'));
            await tester.pumpAndSettle();
            expect(find.byType(MovieCard), findsWidgets);
            final action = tester.widget<FilledButton>(
              find.byType(FilledButton),
            );
            expect(
              action.style?.foregroundColor?.resolve({}),
              (dark ? AppTheme.dark : AppTheme.light).colors.primaryForeground,
            );
            await capture(
              tester,
              '${size.width.toInt()}-${size.height.toInt()}-$dark-$pending-picker',
            );
            expect(tester.takeException(), isNull);
            await tester.tap(find.byType(BackButton));
            await tester.pumpAndSettle();
            await tester.tapAt(
              tester.getTopLeft(find.byType(MovieCard).first) +
                  const Offset(24, 24),
            );
            await tester.pumpAndSettle();
            expect(find.widgetWithText(AppBar, '自定义片单的较长名称'), findsOneWidget);
            await capture(
              tester,
              '${size.width.toInt()}-${size.height.toInt()}-$dark-$pending-group',
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
