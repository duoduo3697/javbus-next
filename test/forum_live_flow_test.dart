import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/forum_signature.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/search/search_page.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'support.dart';

class FixturePlatform extends PlatformActions {
  Uint8List? saved;
  @override
  Future<void> saveImage(Uint8List value) async {
    saved = value;
  }
}

Future<void> mount(
  WidgetTester tester,
  ForumFixtureSite site,
  MemoryStore store,
  Size size, {
  double scale = 1,
  FixturePlatform? platform,
  ForumMediaLoader? media,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({'mainEntry': '/forum'});
  final prefs = await SharedPreferences.getInstance();
  final repo = JavbusForumRepository(site.transport);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (platform != null)
          platformActionsProvider.overrideWithValue(platform),
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        forumReadRepositoryProvider.overrideWithValue(repo),
        catalogProvider.overrideWithValue(
          JavbusCatalogRepository(store, client: site.transport, forum: repo),
        ),
        forumMediaLoaderProvider.overrideWithValue(
          media ??
              (_, _, _) async => base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
              ),
        ),
      ],
      child: const JNextApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'B inline replies align name, body and footer time in both themes',
    (tester) async {
      final site = ForumFixtureSite()
        ..threadMarkup = threadFixture(next: false)
            .replaceAll('12:1</span>', '12:01</span>');
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final time = find.text('2026年1月1日 12:01');
      await tester.scrollUntilVisible(time, 200);
      final comment = find.byKey(const ValueKey('comment-comment_fixture_1'));
      final name = find.descendant(of: comment, matching: find.text('虚构点评者'));
      final content = find.text('虚构点评 1');
      expect(
        tester.getTopLeft(time).dy,
        greaterThan(tester.getTopLeft(content).dy),
      );
      expect(tester.getTopLeft(time).dx, tester.getTopLeft(name).dx);
      expect(tester.getTopLeft(content).dx, tester.getTopLeft(name).dx);
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final container = ProviderScope.containerOf(tester.element(time));
        await container.read(themeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        final color = tester.widget<Text>(time).style!.color!;
        final surface = tester.element(time).theme.colors.card;
        final a = color.computeLuminance(), b = surface.computeLuminance();
        final contrast =
            (a > b ? a + .05 : b + .05) / (a > b ? b + .05 : a + .05);
        expect(contrast, greaterThanOrEqualTo(4.5), reason: mode.name);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reader shows relative times, exposes the exact date and ticks without requests',
    (tester) async {
      final site = ForumFixtureSite()
        ..serverDate = 'Wed, 02 Dec 2026 11:51:43 GMT'
        ..threadMarkup = threadFixture(next: false)
            .replaceAll('authorposton_201', 'authorposton201')
            .replaceAll('2026-01-01 12:00', '2026-12-2 19:51:13')
            .replaceFirst('刚刚', '30 秒前');
      addTearDown(site.transport.close);
      await mount(
        tester,
        site,
        MemoryStore(),
        const Size(412, 892),
        scale: 1.3,
      );
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      expect(find.text('刚刚'), findsOneWidget);
      final name = find.text('虚构作者');
      expect(
        tester.getTopLeft(find.text('刚刚')).dy,
        greaterThan(tester.getTopLeft(name).dy),
      );
      final requests = site.adapter.calls.length;
      await tester.pump(const Duration(minutes: 1));
      expect(site.adapter.calls.length, requests);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 2));
      expect(site.adapter.calls.length, requests);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.longPress(name);
      await tester.pumpAndSettle();
      expect(find.textContaining('2026年12月2日 19:51:13'), findsOneWidget);
      expect(find.text('复制全部').hitTestable(), findsOneWidget);
      expect(site.adapter.calls.where((r) => r.method == 'POST'), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    testWidgets(
      'real forum read routes, inline comments and list context at $size',
      (tester) async {
        final site = ForumFixtureSite(), store = MemoryStore();
        addTearDown(site.transport.close);
        await mount(tester, site, store, size);
        expect(find.text('虚构帖子 1'), findsOneWidget);
        await tester.tap(find.byType(PostTile).first);
        await tester.pumpAndSettle();
        expect(find.byType(RemotePostReader), findsOneWidget);
        expect(find.text('虚构讨论标题'), findsOneWidget);
        final scroll = find.byKey(const ValueKey('reader-javbus:post:101'));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('more-comments-201')),
          300,
          scrollable: find
              .descendant(of: scroll, matching: find.byType(Scrollable))
              .first,
        );
        expect(find.text('虚构点评 1'), findsOneWidget);
        expect(find.text('虚构点评 3'), findsNothing);
        final controller = tester.widget<CustomScrollView>(scroll).controller!;
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('more-comments-201'))),
          alignment: .3,
        );
        await tester.pumpAndSettle();
        final before = controller.offset;
        await tester.tap(find.byKey(const ValueKey('more-comments-201')));
        await tester.pumpAndSettle();
        expect(controller.offset, closeTo(before, 1));
        await tester.scrollUntilVisible(
          find.text('虚构点评 7'),
          200,
          scrollable: find
              .descendant(of: scroll, matching: find.byType(Scrollable))
              .first,
        );
        expect(find.text('虚构点评 8'), findsNothing);
        await tester.tap(find.byTooltip('写回复'));
        await tester.pumpAndSettle();
        expect(find.text('回复发布尚未接入，本轮仅支持浏览'), findsOneWidget);
        if (size.width > 840) {
          await tester.tap(find.byTooltip('关闭详情'));
        } else {
          await tester.tap(find.byType(BackButton));
        }
        await tester.pumpAndSettle();
        expect(find.text('虚构帖子 1'), findsOneWidget);
        expect(store.histories['post'], contains('javbus:post:101'));
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('fully visible signature images remain bounded', (tester) async {
    final site = ForumFixtureSite()
      ..signature =
          '<div class="sign"><img src="https://images.example.test/signature.png" width="2000" height="2000"></div>';
    final store = MemoryStore();
    addTearDown(site.transport.close);
    await mount(tester, site, store, const Size(747, 1194));
    await tester.tap(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    final signature = find.byType(ForumSignature).first;
    await tester.scrollUntilVisible(
      signature,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('reader-javbus:post:101')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    final image = find.descendant(of: signature, matching: find.byType(Image));
    expect(tester.getSize(image).height, lessThanOrEqualTo(144));
    expect(tester.getSize(image).width, lessThanOrEqualTo(240));
    expect(tester.getSize(signature).height, lessThan(240));
    expect(tester.takeException(), isNull);
  });
  testWidgets('unavailable signature image stays compact with a retry', (
    tester,
  ) async {
    final site = ForumFixtureSite()
      ..signature =
          '<div class="sign"><img src="https://images.example.test/signature.png" width="2000" height="2000"></div>';
    final store = MemoryStore();
    addTearDown(site.transport.close);
    await mount(
      tester,
      site,
      store,
      const Size(412, 892),
      media: (_, _, _) async => throw StateError('unavailable fixture'),
    );
    await tester.tap(find.text('虚构帖子 1'));
    await tester.pumpAndSettle();
    final signature = find.byType(ForumSignature).first;
    await tester.scrollUntilVisible(
      signature,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('reader-javbus:post:101')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: signature, matching: find.text('加载失败 · 点击重试')),
      findsOneWidget,
    );
    expect(find.byTooltip('重试签名图片'), findsOneWidget);
    expect(find.text('展开签名'), findsNothing);
    expect(tester.getSize(signature).height, lessThan(128));
    await tester.tap(
      find.descendant(of: signature, matching: find.text('加载失败 · 点击重试')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ForumImageGallery), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('long signatures are fully shown in the lazy real reader', (
    tester,
  ) async {
    final site = ForumFixtureSite()
      ..signature =
          '<div class="sign">${List.generate(40, (i) => '<p>Signature line $i</p>').join()}</div>';
    final store = MemoryStore();
    addTearDown(site.transport.close);
    await mount(tester, site, store, const Size(747, 1194));
    await tester.tap(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    final reader = find.byKey(const ValueKey('reader-javbus:post:101'));
    await tester.scrollUntilVisible(
      find.byType(ForumSignature).first,
      300,
      scrollable: find
          .descendant(of: reader, matching: find.byType(Scrollable))
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('个性签名'), findsNothing);
    expect(find.text('Signature line 39'), findsWidgets);
    expect(find.text('展开签名'), findsNothing);
    expect(find.text('收起签名'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'search failure retains results and submission never auto-replays',
    (tester) async {
      final site = ForumFixtureSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      await mount(tester, site, store, const Size(412, 892));
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.byType(SearchPage), findsOneWidget);
      await tester.enterText(find.byType(EditableText), '网站');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pumpAndSettle();
      expect(find.text('虚构搜索结果'), findsWidgets);
      expect(
        find.descendant(of: find.byType(PostTile), matching: find.text('网站建议')),
        findsWidgets,
      );
      for (final label in ['帖子', '影片', '综合', '帖子']) {
        await tester.tap(find.widgetWithText(Tab, label));
        await tester.pumpAndSettle();
      }
      final searches = site.adapter.calls
          .where((r) => r.uri.path == '/forum/search.php')
          .length;
      await tester.enterText(find.byType(EditableText), '另一个关键词');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pumpAndSettle();
      expect(find.textContaining('论坛搜索受限'), findsOneWidget);
      expect(find.text('虚构搜索结果'), findsNothing);
      await tester.tap(find.widgetWithText(Tab, '帖子'));
      await tester.pumpAndSettle();
      expect(find.text('上次搜索「网站」'), findsOneWidget);
      expect(find.text('虚构搜索结果'), findsOneWidget);
      expect(
        site.adapter.calls.where((r) => r.uri.path == '/forum/search.php'),
        hasLength(searches),
      );
      expect(site.adapter.calls.where((r) => r.method == 'POST'), hasLength(1));
      await tester.pump(const Duration(seconds: 61));
      expect(find.text('论坛搜索已可重试'), findsOneWidget);
      for (final label in ['综合', '影片', '演员', '帖子']) {
        await tester.tap(find.widgetWithText(Tab, label));
        await tester.pumpAndSettle();
      }
      expect(site.adapter.calls.where((r) => r.method == 'POST'), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('narrow large text reader preserves body and readonly controls', (
    tester,
  ) async {
    final site = ForumFixtureSite(), store = MemoryStore();
    addTearDown(site.transport.close);
    await mount(tester, site, store, const Size(320, 640), scale: 1.6);
    await tester.tap(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(RemotePostReader), findsOneWidget);
    expect(find.byTooltip('写回复'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'real image viewer opens, scales and saves one neutral PNG through the platform',
    (tester) async {
      final site = ForumFixtureSite(),
          store = MemoryStore(),
          platform = FixturePlatform();
      addTearDown(site.transport.close);
      await mount(
        tester,
        site,
        store,
        const Size(412, 892),
        platform: platform,
      );
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final scroll = find.byKey(const ValueKey('reader-javbus:post:101'));
      final image = find
          .descendant(of: scroll, matching: find.byType(ForumImageView))
          .first;
      await tester.scrollUntilVisible(
        image,
        200,
        scrollable: find
            .descendant(of: scroll, matching: find.byType(Scrollable))
            .first,
      );
      await Scrollable.ensureVisible(tester.element(image), alignment: .3);
      await tester.pumpAndSettle();
      await tester.tap(image);
      await tester.pumpAndSettle();
      expect(find.byType(ForumImageGallery), findsOneWidget);
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .maxScale,
        4,
      );
      await tester.longPress(find.byType(InteractiveViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存到相册'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(platform.saved?.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'a later-page floor restores without downloading all preceding reply pages',
    (tester) async {
      final site = ForumFixtureSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      await mount(tester, site, store, const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final scroll = find.byKey(const ValueKey('reader-javbus:post:101'));
      await tester.scrollUntilVisible(
        find.text('#16'),
        300,
        scrollable: find
            .descendant(of: scroll, matching: find.byType(Scrollable))
            .first,
      );
      final readerState = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final loadingComments = readerState.reader.moreComments('202');
      await tester.pumpAndSettle();
      await loadingComments;
      await Scrollable.ensureVisible(
        tester.element(find.text('#16')),
        alignment: 0,
      );
      await tester.pumpAndSettle();
      final rc = tester.widget<CustomScrollView>(scroll).controller!;
      rc.jumpTo((rc.offset + 100).clamp(0, rc.position.maxScrollExtent));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final saved = jsonDecode(
        store.values['forum-reading/javbus:post:101']!,
      ) as Map<String, dynamic>;
      expect(saved['pid'], '202');
      expect(saved['page'], contains('page=2'));
      final requestsBeforeRestore = site.adapter.calls.length;
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final restoredPages = site.adapter.calls
          .skip(requestsBeforeRestore)
          .where((r) => r.uri.queryParameters['mod'] == 'viewthread');
      expect(restoredPages, isNotEmpty);
      expect(
        restoredPages.every((r) => r.uri.queryParameters['page'] == '2'),
        isTrue,
      );
      // Follow the saved block rather than assuming a particular quote height.
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final anchor = find.byKey(state.keys['202:${saved['block']}']!);
      final restored = tester.widget<CustomScrollView>(scroll).controller!;
      final top = tester.getTopLeft(scroll).dy;
      if (restored.offset >= restored.position.maxScrollExtent - 1) {
        // Expanded inline replies are not persisted; the compact restored page
        // may end before the saved paragraph can reach the viewport top.
        expect(tester.getBottomLeft(anchor).dy, greaterThan(top));
        expect(
          tester.getTopLeft(anchor).dy,
          lessThan(tester.getBottomLeft(scroll).dy),
        );
      } else {
        expect(
          tester.getTopLeft(anchor).dy,
          closeTo(top - (saved['offset'] as num), 24),
        );
      }
      expect(find.text('#1'), findsNothing);
      expect(restored.offset, greaterThanOrEqualTo(0));
      restored.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('加载前面的楼层'), findsNothing);
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator).last)
          .onRefresh();
      await tester.pumpAndSettle();
      await refresh;
      await tester.pumpAndSettle();
      expect(state.reader.floors.any((floor) => floor.floor == 1), isTrue);
      expect(state.reader.previous, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
