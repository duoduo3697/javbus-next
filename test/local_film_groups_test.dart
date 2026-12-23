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

import 'local_media_categories_test.dart' show indexed, file, owner;
import 'local_media_test.dart'
    show video, other, movie, root, MediaPlatformFixture;
import 'support.dart';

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
          catalogProvider.overrideWithValue(TestCatalogRepository()),
          catalogMediaLoaderProvider.overrideWithValue((_, _) async => poster),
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
    'card selection creates a group, excludes owned items, opens and dissolves without file changes',
    (tester) async {
      final media = await indexed([video, other, file('第三部.mp4', 'third')]);
      await media.saveFilmGroup(owner, '已有组', {video.id});
      await mount(tester, media);
      await tester.tap(find.text('新建组'));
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
      expect(find.textContaining('影片组 ·'), findsNWidgets(2));
      expect(find.text(other.name), findsNothing);
      await tester.tap(find.text('新分组'));
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsOneWidget);
      await tester.tap(find.byTooltip('管理影片组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '新名称');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('新名称'), findsOneWidget);
      await tester.tap(find.byTooltip('管理影片组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解散影片组'));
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
      await tester.tap(find.byTooltip('管理影片组'));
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
        await tester.tap(find.text('移出影片组'));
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
      await tester.tap(find.text('新建组'));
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
      await tester.tap(find.text('新建组'));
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
            await media.saveFilmGroup(owner, '自定义影片组的较长名称', {
              video.id,
              other.id,
            });
            await mount(tester, media, pending: pending, dark: dark);
            expect(find.textContaining('影片组 ·'), findsOneWidget);
            expect(find.byType(MovieCard), findsNWidgets(2));
            await capture(
              tester,
              '${size.width.toInt()}-${size.height.toInt()}-$dark-$pending-home',
            );
            await tester.tap(find.text('新建组'));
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
            expect(find.widgetWithText(AppBar, '自定义影片组的较长名称'), findsOneWidget);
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
