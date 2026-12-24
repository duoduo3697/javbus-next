import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/forum_thread_controller.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'forum_reading_finish_test.dart' show ReadingSite, finishRestoring;
import 'forum_media_layout_test.dart' show bitmap;
import 'support.dart';
import 'javbus_test.dart' show body, page;

class ChangingSnapshot implements ForumReadRepository, ForumSnapshots {
  final pending = Completer<ForumThreadPage>();
  ForumThreadPage make(bool tall) => JavbusForumParser.thread(
    page(
      threadFixture(next: false).replaceFirst(
        '<p>虚构首楼正文',
        '${List.generate(160, (i) => '<p>缓存段落 $i ${tall ? List.filled(25, '虚构长文本').join() : '简短'}</p>').join()}<p>虚构首楼正文',
      ),
      path: '/forum/forum.php?mod=viewthread&tid=101&page=1',
    ),
    'javbus:post:101',
  );
  @override
  Future<ForumThreadPage?> cachedThread(String id, {Uri? pageUrl}) async =>
      make(true);
  @override
  Future<ForumThreadPage> thread(String id, {Uri? pageUrl, String? pid}) =>
      pending.future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PagedLongSite extends ForumFixtureSite {
  bool failPrevious = false;
  @override
  ResponseBody respond(RequestOptions request) {
    if (failPrevious &&
        request.uri.queryParameters['mod'] == 'viewthread' &&
        request.uri.queryParameters['page'] != '2') {
      return body('unavailable', status: 503);
    }
    if (request.uri.queryParameters['mod'] == 'viewthread' &&
        request.uri.queryParameters['page'] == '2') {
      return body(
        threadFixture(second: true, next: false).replaceFirst(
          '<p>虚构后页回复',
          '${List.generate(100, (i) => '<p>后页虚构段落 $i</p>').join()}<p>虚构后页回复',
        ),
      );
    }
    if (request.uri.queryParameters['mod'] == 'viewthread' &&
        request.uri.queryParameters['authorid'] != null) {
      return body(
        threadFixture().replaceAll(
          '&page=2',
          '&page=2&authorid=${request.uri.queryParameters['authorid']}',
        ),
      );
    }
    return super.respond(request);
  }
}

void main() {
  test(
    'previous-page failure retains loaded pages and retry prepends once',
    () async {
      final site = PagedLongSite();
      addTearDown(site.transport.close);
      final controller = ForumThreadController(
        JavbusForumRepository(site.transport),
        'javbus:post:101',
      );
      addTearDown(controller.dispose);
      await controller.refresh(
        pageUrl: Uri.parse(
          'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=2&authorid=77',
        ),
      );
      final previous = controller.previous;
      expect(previous!.queryParameters['authorid'], '77');
      site.failPrevious = true;
      await controller.earlier();
      expect(controller.failedEarlier, isTrue);
      expect(controller.previous, previous);
      expect(controller.floors.map((f) => f.id), ['202']);
      site.failPrevious = false;
      await controller.retry();
      expect(controller.error, isNull);
      expect(controller.previous, isNull);
      expect(controller.next, isNull);
      expect(controller.floors.map((f) => f.id), ['201', '202']);
      await controller.refreshPage(controller.floors.last.pageUri!);
      expect(controller.floors.map((f) => f.id), ['201', '202']);
      expect(
        site.adapter.calls.every((request) => request.method == 'GET'),
        isTrue,
      );
    },
  );

  for (final pid in ['201', '999']) {
    testWidgets(
      'missing anchor $pid keeps the original record until a user drag',
      (tester) async {
        final site = ReadingSite(), store = MemoryStore();
        addTearDown(site.transport.close);
        final original = jsonEncode({
          'pid': pid,
          'block': 999,
          'offset': 7,
          'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
        });
        store.values['forum-reading/javbus:post:101'] = original;
        await mount(tester, site, store, const Size(412, 892));
        await tester.tap(find.byType(PostTile).first);
        await tester.pumpAndSettle();
        final state = tester.state<RemotePostReaderState>(
          find.byType(RemotePostReader),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await state.saveReadingPosition();
        expect(store.values[state.positionKey], original);
        final scroll = find.byKey(const ValueKey('reader-javbus:post:101'));
        await tester.drag(scroll, const Offset(0, -350));
        await tester.pumpAndSettle();
        await state.saveReadingPosition();
        expect(store.values[state.positionKey], isNot(original));
        expect(jsonDecode(store.values[state.positionKey]!)['pid'], '201');
      },
    );
  }

  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'prepending preserves the reading anchor at $size dark=$dark scale=1.3',
        (tester) async {
          final site = PagedLongSite(), store = MemoryStore();
          addTearDown(site.transport.close);
          store.values['forum-reading/javbus:post:101'] = jsonEncode({
            'pid': '202',
            'block': 30,
            'offset': 9,
            'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=2',
          });
          await mount(tester, site, store, size, scale: 1.3);
          final container = ProviderScope.containerOf(
            tester.element(find.byType(PostTile).first),
          );
          await container
              .read(themeProvider.notifier)
              .select(dark ? ThemeMode.dark : ThemeMode.light);
          await tester.pumpAndSettle();
          await tester.tap(find.byType(PostTile).first);
          await tester.pumpAndSettle();
          final state = tester.state<RemotePostReaderState>(
            find.byType(RemotePostReader),
          );
          await state.saveReadingPosition();
          final saved = jsonDecode(store.values[state.positionKey]!);
          final target = find.byKey(state.keys['202:${saved['block']}']!);
          final before = tester.getTopLeft(target).dy;
          final loading = state.loadEarlier();
          await tester.pumpAndSettle();
          await loading;
          expect(state.reader.floors.map((floor) => floor.id), ['201', '202']);
          expect(tester.getTopLeft(target).dy, closeTo(before, 2));
          expect(state.reader.previous, isNull);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'failed previous page retries by a new drag without a permanent button',
    (tester) async {
      final site = PagedLongSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      await mount(tester, site, store, const Size(412, 892));
      GoRouter.of(tester.element(find.byType(PostTile).first))
          .push('/post/javbus:post:101?page=2');
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      site.failPrevious = true;
      final failed = state.loadEarlier();
      await tester.pumpAndSettle();
      await failed;
      expect(state.reader.failedEarlier, isTrue);
      expect(find.text('前文加载失败，重试'), findsNothing);
      expect(find.text('前文加载失败，再次向前翻阅重试'), findsOneWidget);
      final calls = site.adapter.calls.length;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(site.adapter.calls.length, calls);
      site.failPrevious = false;
      await tester.drag(
        find.byKey(const ValueKey('reader-javbus:post:101')),
        const Offset(0, 160),
      );
      await tester.pumpAndSettle();
      expect(state.reader.error, isNull);
      expect(state.reader.floors.map((f) => f.id), ['201', '202']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'scrolling down from a later page header does not fetch earlier pages',
    (tester) async {
      final site = PagedLongSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      await mount(tester, site, store, const Size(412, 892));
      GoRouter.of(tester.element(find.byType(PostTile).first))
          .push('/post/javbus:post:101?page=2');
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      expect(state.reader.previous, isNotNull);
      await tester.drag(
        find.byKey(const ValueKey('reader-javbus:post:101')),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      expect(state.reader.floors.map((f) => f.id), ['202']);
      expect(state.reader.current!.queryParameters['page'], '2');
    },
  );

  testWidgets(
    'loading previous content at the page header retains the floor screen position',
    (tester) async {
      final site = PagedLongSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      store.values['forum-reading/javbus:post:101'] = jsonEncode({
        'pid': '202',
        'block': -1,
        'offset': 0,
        'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=2',
      });
      await mount(tester, site, store, const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      // Move to the header without a user scroll triggering automatic pagination.
      state.restoring = true;
      state.scroll.jumpTo(0);
      await tester.pumpAndSettle();
      state.restoring = false;
      final floor = find.byKey(state.keys['202:-1']!);
      final before = tester.getTopLeft(floor).dy;
      expect(find.text('加载前面的楼层'), findsNothing);
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator).last)
          .onRefresh();
      await tester.pumpAndSettle();
      await refresh;
      await tester.pumpAndSettle();
      expect(state.reader.floors.map((f) => f.id), ['201', '202']);
      expect(tester.getTopLeft(floor).dy, closeTo(before, 2));
    },
  );

  testWidgets('late image dimensions preserve the visible paragraph', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(() => bitmap(750, 1600)))!;
    final image = Completer<Uint8List>();
    final store = MemoryStore(), site = ForumFixtureSite();
    addTearDown(site.transport.close);
    final paragraphs = List.generate(
      100,
      (i) =>
          '${i == 30 ? '<img src="https://images.example.test/geometry.png">' : ''}<p>尺寸变化虚构段落 $i</p>',
    ).join();
    site.threadMarkup = threadFixture(next: false)
        .replaceFirst('<p>虚构首楼正文', '$paragraphs<p>虚构首楼正文');
    store.values['forum-reading/javbus:post:101'] = jsonEncode({
      'pid': '201',
      'block': 35,
      'offset': 0,
      'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
    });
    await mount(
      tester,
      site,
      store,
      const Size(412, 892),
      media: (value, _) async =>
          value.path.endsWith('/geometry.png') ? image.future : bytes,
    );
    await tester.tap(find.byType(PostTile).first);
    await finishRestoring(tester);
    await tester.pump();
    final state = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    final target = find.byKey(state.keys['201:35']!);
    final before = tester.getTopLeft(target).dy;
    image.complete(bytes);
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(target).dy, closeTo(before, 2));
    await state.saveReadingPosition();
    expect(jsonDecode(store.values[state.positionKey]!)['block'], 35);
  });

  testWidgets(
    'refresh preserves preceding pages and reopening can prepend them',
    (tester) async {
      final site = PagedLongSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      await mount(tester, site, store, const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final more = state.reader.more();
      await tester.pumpAndSettle();
      await more;
      expect(state.reader.floors.map((f) => f.id), ['201', '202']);
      await tester.ensureVisible(find.text('#16'));
      state.scroll.jumpTo(state.scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator).last)
          .onRefresh();
      await tester.pumpAndSettle();
      await refresh;
      expect(state.reader.floors.map((f) => f.id), ['201', '202']);
      expect(state.reader.next, isNull);
      await state.saveReadingPosition();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final reopened = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      expect(reopened.reader.floors.map((f) => f.id), ['202']);
      await tester.drag(
        find.byKey(const ValueKey('reader-javbus:post:101')),
        const Offset(0, 10000),
      );
      await tester.pumpAndSettle();
      expect(reopened.reader.floors.map((f) => f.id), ['201', '202']);
      expect(reopened.reader.previous, isNull);
    },
  );

  testWidgets('leaving before debounce saves the latest visible block', (
    tester,
  ) async {
    final site = ReadingSite(), store = MemoryStore();
    addTearDown(site.transport.close);
    await mount(tester, site, store, const Size(412, 892));
    await tester.tap(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    final state = tester.state<RemotePostReaderState>(
      find.byType(RemotePostReader),
    );
    await state.saveReadingPosition();
    final before = store.values[state.positionKey];
    state.scroll.jumpTo(3500);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(jsonDecode(before!)['block'], -1);
    expect(
      jsonDecode(store.values[state.positionKey]!)['block'],
      greaterThan(0),
    );
  });

  testWidgets(
    'a distant same-page floor restores without a fixed screen budget',
    (tester) async {
      final site = ForumFixtureSite(), store = MemoryStore();
      addTearDown(site.transport.close);
      final paragraphs = List.generate(
        4500,
        (i) => '<p>长帖诊断段落 $i：这是仅用于离线回归的虚构内容。</p>',
      ).join();
      site.threadMarkup =
          threadFixture(next: false)
              .replaceFirst('<p>虚构首楼正文', '$paragraphs<p>虚构首楼正文') +
          threadFixture(second: true, next: false).replaceFirst(
            '<p>虚构后页回复',
            '${List.generate(100, (i) => '<p>目标楼层虚构段落 $i</p>').join()}<p>虚构后页回复',
          );
      store.values['forum-reading/javbus:post:101'] = jsonEncode({
        'pid': '202',
        'block': -1,
        'offset': 0,
        'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
      });
      await mount(tester, site, store, const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      expect(state.restoring, isFalse);
      expect(state.scroll.offset, greaterThan(0));
      expect(state.reader.floors.any((f) => f.id == '202'), isTrue);
      final target = find.byKey(state.keys['202:-1']!);
      final viewport = find.byKey(const ValueKey('reader-javbus:post:101'));
      expect(tester.getRect(target).overlaps(tester.getRect(viewport)), isTrue);
      await state.saveReadingPosition();
      expect(jsonDecode(store.values[state.positionKey]!)['pid'], '202');
    },
  );

  testWidgets(
    'fresh shorter content restores backward and retains the saved block',
    (tester) async {
      final repository = ChangingSnapshot(), store = MemoryStore();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 892);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      store.values['forum-reading/javbus:post:101'] = jsonEncode({
        'pid': '201',
        'block': 70,
        'offset': 0,
        'page': 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1',
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(store),
            forumReadRepositoryProvider.overrideWithValue(repository),
            catalogProvider.overrideWithValue(TestCatalogRepository()),
          ],
          child: const JNextApp(initialLocation: '/post/javbus:post:101'),
        ),
      );
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final f = find.byType(RemotePostReader);
        if (f.evaluate().isNotEmpty &&
            !tester.state<RemotePostReaderState>(f).restoring) {
          break;
        }
      }
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      final before = state.scroll.offset;
      expect(before, greaterThan(0));
      // The preview is now revealed; paint it before the network completes.
      await tester.pump(const Duration(milliseconds: 16));
      repository.pending.complete(repository.make(false));
      var heldFrames = 0;
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is CircularProgressIndicator &&
                w.semanticsLabel == '正在恢复阅读位置',
          ),
          findsNothing,
          reason:
              'An already readable thread must not return to a blank loader',
        );
        final held = find.byKey(const ValueKey('reader-held-frame'));
        if (held.evaluate().isNotEmpty) {
          heldFrames++;
          expect(tester.widget<RawImage>(held).image!.width, greaterThan(0));
          final screen = tester.getRect(find.byType(RemotePostReader));
          final toolbar = tester.getRect(find.byType(AppBar));
          expect(
            tester.getRect(held),
            Rect.fromLTRB(
              screen.left,
              toolbar.bottom,
              screen.right,
              screen.bottom,
            ),
          );
        } else {
          expect(find.textContaining('缓存段落'), findsWidgets);
        }
        if (!state.restoring) break;
      }
      expect(heldFrames, greaterThan(0));
      expect(state.restoring, isFalse);
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byKey(const ValueKey('reader-held-frame')), findsNothing);
      expect(state.scroll.offset, greaterThan(0));
      expect(state.reader.floors.first.content.length, greaterThan(70));
      await tester.pump(const Duration(milliseconds: 600));
      await state.saveReadingPosition();
      expect(jsonDecode(store.values[state.positionKey]!)['block'], 70);
    },
  );
}
