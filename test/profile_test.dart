import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/post_reader.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';

import 'support.dart';

import 'package:jnext/features/profile/profile_repository.dart';

import 'fixture_catalog.dart';

class TestPlatform extends PlatformActions {
  int bytes = 120;
  @override
  Future<int> cacheBytes() async => bytes;
  @override
  Future<void> clearCache() async {
    bytes = 0;
  }
}

class _CountedIds extends ListBase<String> {
  _CountedIds(this.ids);
  final List<String> ids;
  int reads = 0;

  @override
  int get length => ids.length;
  @override
  set length(int value) => throw UnsupportedError('fixed');
  @override
  String operator [](int index) {
    reads++;
    return ids[index];
  }

  @override
  void operator []=(int index, String value) => throw UnsupportedError('fixed');
}

class _HistoryReadStore extends MemoryStore {
  final reads = <String>[];
  final times = <String, DateTime>{};
  late _CountedIds lastIds;

  @override
  Future<List<String>> history(String kind) async {
    reads.add('ids/$kind');
    return lastIds = _CountedIds(await super.history(kind));
  }

  @override
  Future<Map<String, DateTime>> historyTimes(String kind) async {
    reads.add('times/$kind');
    return Map.of(times);
  }

  @override
  Future<Map<String, String>> records(String prefix) {
    if (prefix == 'forum-reading/') reads.add('positions');
    return super.records(prefix);
  }
}

class PartialHistoryStore extends MemoryStore {
  bool fail = true;
  @override
  Future<void> removeHistory(String kind, {String? id}) async {
    if (fail && id == 'javbus:post:101') {
      throw StateError('fixture write failure');
    }
    await super.removeHistory(kind, id: id);
  }
}

Future<void> launch(
  WidgetTester tester,
  MemoryStore store, {
  Size size = const Size(412, 892),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(FixtureCatalogRepository()),
        platformActionsProvider.overrideWithValue(TestPlatform()),
      ],
      child: const JNextApp(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('我的'));
  await tester.pumpAndSettle();
}

ProviderContainer container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(JNextApp)));
Future<void> navigate(WidgetTester tester, String path) async {
  unawaited(GoRouter.of(tester.element(find.byType(Scaffold).last)).push(path));
  await tester.pumpAndSettle();
}

void main() {
  test('forum read lookups reuse one ID set until history changes', () async {
    final store = _HistoryReadStore();
    store.histories['post'] = List.generate(500, (i) => 'javbus:post:${i + 1}');
    final scope = ProviderContainer(
      overrides: [localStoreProvider.overrideWithValue(store)],
    );
    addTearDown(scope.dispose);
    final posts = browsingProvider('post');
    final subscription = scope.listen(posts, (_, _) {});
    addTearDown(subscription.close);
    final loaded = await scope.read(posts.future);
    for (var i = 0; i < 100; i++) {
      expect(loaded.contains('javbus:post:500'), isTrue);
      expect(loaded.contains('javbus:post:501'), isFalse);
    }
    expect(store.lastIds.reads, lessThanOrEqualTo(500));
    expect(store.reads, ['ids/post']);
    store.histories['post'] = ['javbus:post:501'];
    scope.invalidate(posts);
    final refreshed = await scope.read(posts.future);
    expect(refreshed.contains('javbus:post:500'), isFalse);
    expect(refreshed.contains('javbus:post:501'), isTrue);
    expect(store.reads, ['ids/post', 'ids/post']);
  });

  testWidgets(
    'history reads ordered times once and skips duplicate or empty position reads',
    (tester) async {
      final store = _HistoryReadStore();
      final year = DateTime.now().year;
      const first = 'javbus:movie:FIXTURE-1', second = 'javbus:movie:FIXTURE-0';
      store.times[first] = DateTime(year, 2, 3, 10, 15);
      store.times[second] = DateTime(year - 1, 1, 2, 11, 30);
      store.histories['post'] = ['javbus:post:100'];
      const key = 'forum-reading/javbus:post:100';
      store.values[key] = '{"pid":"1001","floor":36}';
      await launch(tester, store);
      store.reads.clear();
      await navigate(tester, '/me/history');
      expect(store.reads, ['times/movie']);
      expect(find.text('浏览于 02-03 10:15'), findsOneWidget);
      expect(find.text('浏览于 ${year - 1}-01-02 11:30'), findsOneWidget);
      expect(
        tester
            .widgetList<MovieCard>(find.byType(MovieCard))
            .map((card) => card.id),
        [first, second],
      );

      store.reads.clear();
      await tester.tap(find.text('帖子'));
      await tester.pumpAndSettle();
      expect(store.reads, ['ids/post', 'positions']);
      expect(find.text('读到 36 楼'), findsOneWidget);
      final scope = container(tester);
      store.reads.clear();
      store.values[key] = '{"pid":"1002","floor":37}';
      scope.invalidate(browsingProvider('post'));
      await tester.pumpAndSettle();
      expect(store.reads, ['ids/post', 'positions']);
      expect(find.text('读到 37 楼'), findsOneWidget);
      store.reads.clear();
      store.histories['post'] = [];
      scope.invalidate(browsingProvider('post'));
      await tester.pumpAndSettle();
      expect(store.reads, ['ids/post']);
      expect(find.text('读到 37 楼'), findsNothing);
      expect(find.text('还没有浏览历史'), findsOneWidget);
    },
  );

  test('history dates omit only the current year in compact mode', () {
    final year = DateTime.now().year;
    expect(
      movieHistoryTime(DateTime(year, 3, 2, 5, 8), compact: true),
      '浏览于 03-02 05:08',
    );
    expect(
      movieHistoryTime(DateTime(year - 1, 3, 2, 5, 8), compact: true),
      '浏览于 ${year - 1}-03-02 05:08',
    );
    expect(
      movieHistoryTime(DateTime(year, 3, 2, 5, 8)),
      '浏览于 $year-03-02 05:08',
    );
  });

  for (final size in const [
    Size(390, 812),
    Size(844, 390),
    Size(800, 1100),
    Size(1040, 720),
  ]) {
    testWidgets(
      'history long press, cancel, back and clear stay in the current tab $size',
      (tester) async {
        final store = MemoryStore();
        const first = 'javbus:movie:FIXTURE-0',
            second = 'javbus:movie:FIXTURE-1';
        store.histories['movie'] = [first, second];
        store.histories['post'] = ['javbus:post:100', 'javbus:post:101'];
        store.values['forum-reading/javbus:post:100'] =
            '{"pid":"1001","floor":36}';
        store.saved.add(first);
        store.drafts['example'] = 'draft';
        await launch(tester, store, size: size);
        await navigate(tester, '/me/history');
        final movie = find.byKey(const ValueKey(first));
        Future<void> press(Finder card) async {
          await tester.longPressAt(
            tester.getTopLeft(card) + const Offset(48, 42),
          );
          await tester.pumpAndSettle();
        }

        Future<void> tap(String text) async {
          await tester.tap(find.text(text).last);
          await tester.pumpAndSettle();
        }

        expect(find.text('管理'), findsNothing);
        expect(find.text('清空本类'), findsNothing);
        expect(find.text('清空影片历史'), findsNothing);
        expect(find.textContaining('最近 2 条'), findsNothing);
        await press(movie);
        expect(find.text('已选 1 项'), findsOneWidget);
        expect(tester.widget<MovieCard>(movie).selected, true);
        expect(find.byTooltip('历史操作'), findsNothing);
        expect(find.text('帖子'), findsNothing);
        await tap('全选');
        expect(find.text('已选 2 项'), findsOneWidget);
        await tap('取消全选');
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '移除所选'))
              .onPressed,
          isNull,
        );
        await tester.tapAt(tester.getTopLeft(movie) + const Offset(48, 42));
        await tester.pumpAndSettle();
        await tap('清空影片历史');
        await tap('取消');
        expect(find.text('已选 1 项'), findsOneWidget);
        expect(await store.history('movie'), [first, second]);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('已选 1 项'), findsNothing);
        expect(movie, findsOneWidget);
        await press(movie);
        await tap('移除所选');
        await tap('移除');
        expect(await store.history('movie'), [second]);
        expect(find.text('移除所选'), findsNothing);
        await tap('帖子');
        expect(find.text('读到 36 楼'), findsOneWidget);
        await press(find.byType(PostTile));
        expect(find.text('读到 36 楼'), findsOneWidget);
        expect(find.text('清空帖子历史'), findsOneWidget);
        await tester.tap(find.byTooltip('退出管理'));
        await tester.pumpAndSettle();
        await tester.longPress(find.text('内容不可用'));
        await tester.pumpAndSettle();
        expect(find.text('已选 1 项'), findsOneWidget);
        await tap('清空帖子历史');
        expect(find.text('清空帖子历史？'), findsOneWidget);
        await tap('清空');
        expect(await store.history('post'), isEmpty);
        expect(await store.history('movie'), [second]);
        expect(find.text('还没有浏览历史'), findsOneWidget);
        expect(store.saved, contains(first));
        expect(store.drafts['example'], 'draft');
        await tap('影片');
        await press(find.byKey(const ValueKey(second)));
        await tap('清空影片历史');
        await tap('清空');
        expect(await store.history('movie'), isEmpty);
        expect(find.byTooltip('退出管理'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('managing a scrolled movie keeps the long-pressed card visible', (
    tester,
  ) async {
    final store = MemoryStore();
    store.histories['movie'] = [
      for (int i = 0; i < 32; i++) 'javbus:movie:FIXTURE-$i',
    ];
    await launch(tester, store);
    await navigate(tester, '/me/history');
    final grid = find.byKey(const PageStorageKey('history-movie'));
    await tester.drag(grid, const Offset(0, -1220));
    await tester.pumpAndSettle();
    final card = find
        .descendant(of: grid, matching: find.byType(MovieCard))
        .hitTestable()
        .first;
    final id = tester.widget<MovieCard>(card).id;
    final target = find.byKey(ValueKey(id));
    final origin = tester.getCenter(target);
    GridView currentGrid() => tester.widget(grid);
    final layout = currentGrid().gridDelegate;
    final content = tester.widget<MovieCard>(target).content;
    await tester.longPress(card);
    await tester.pumpAndSettle();
    expect(tester.widget<MovieCard>(target).selected, true);
    expect(tester.getCenter(target).dy, closeTo(origin.dy - 48, 1));
    expect(currentGrid().gridDelegate.shouldRelayout(layout), isFalse);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.widget<MovieCard>(target).selected, isFalse);
    expect(tester.widget<MovieCard>(target).content, same(content));
    expect(currentGrid().gridDelegate.shouldRelayout(layout), isFalse);
    await tester.tap(find.byTooltip('退出管理'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(target).dy, closeTo(origin.dy, 1));
  });

  testWidgets('history management preserves failed selections and favorites', (
    tester,
  ) async {
    final store = PartialHistoryStore();
    store.histories['post'] = ['javbus:post:100', 'javbus:post:101'];
    store.saved.addAll(store.histories['post']!);
    await launch(tester, store);
    await navigate(tester, '/me/history');
    await tester.tap(find.text('帖子'));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(PostTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 项'), findsOneWidget);
    await tester.tap(find.text('移除所选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除').last);
    await tester.pumpAndSettle();
    expect(await store.history('post'), ['javbus:post:101']);
    expect(find.text('已选 1 项'), findsOneWidget);
    expect(find.textContaining('剩余记录保留'), findsOneWidget);
    expect(store.saved.length, 2);
    store.fail = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除所选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除').last);
    await tester.pumpAndSettle();
    expect(await store.history('post'), isEmpty);
    expect(store.saved.length, 2);
    expect(find.byType(PostReader), findsNothing);
    expect(tester.takeException(), isNull);
  });
  test('retired demo records cannot create an account or enter real guest favorites', () async {
    final store = MemoryStore();
    store.values['profile:session'] = '"mock:demo-0"';
    store.values['profile:account:mock:demo-0'] = '{"name":"旧演示账号"}';
    store.owners['mock:guest'] = {'post-0'};
    store.saved.add('javbus:movie:FIXTURE-0');
    final c = ProviderContainer(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(FixtureCatalogRepository()),
      ],
    );
    addTearDown(c.dispose);
    final account = await c.read(profileProvider.future);
    expect(account.owner, 'javbus:guest');
    expect(account.signedIn, isFalse);
    expect(await c.read(favoritesProvider.future), {'javbus:movie:FIXTURE-0'});
    expect(store.owners['mock:guest'], {'post-0'});
  });

  testWidgets(
    'post history shares cards and deletion preserves favorites without opening a thread',
    (tester) async {
      final store = MemoryStore();
      store.histories['post'] = ['javbus:post:100'];
      store.saved.add('javbus:post:100');
      await launch(tester, store, size: const Size(1280, 800));
      await navigate(tester, '/me/history');
      await tester.tap(find.text('帖子'));
      await tester.pumpAndSettle();
      expect(find.byType(PostTile), findsOneWidget);
      expect(
        tester.getSize(find.byType(PostTile)).width,
        lessThanOrEqualTo(760),
      );
      await tester.tap(find.byTooltip('历史操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从历史移除'));
      await tester.pumpAndSettle();
      expect(find.text('还没有浏览历史'), findsOneWidget);
      expect(find.byType(PostReader), findsNothing);
      expect(await store.history('post'), isEmpty);
      expect(store.saved, contains('javbus:post:100'));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'four roots retain favorite reading position across branches and rotation',
    (tester) async {
      final store = MemoryStore();
      store.saved.addAll([
        for (var i = 0; i < 30; i++) 'javbus:movie:FIXTURE-$i',
      ]);
      await launch(tester, store);
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      final movies = find.byKey(const PageStorageKey('favorites-movie'));
      await tester.drag(movies, const Offset(0, -650));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(of: movies, matching: find.byType(Scrollable))
                .first,
          )
          .position;
      final offset = position.pixels;
      expect(offset, greaterThan(100));
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('profile-drafts')), findsNothing);
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(offset, 1));
      final portrait = tester.view.physicalSize;
      final cards = find.descendant(
        of: movies,
        matching: find.byType(MovieCard),
      );
      final center = tester.getCenter(movies).dy;
      double distance(MovieCard card) =>
          (tester.getCenter(find.byWidget(card)).dy - center).abs();
      final anchor = tester
          .widgetList<MovieCard>(cards)
          .reduce((a, b) => distance(a) <= distance(b) ? a : b);
      tester.view.physicalSize = const Size(892, 412);
      await tester.pumpAndSettle();
      // Wider cards change the pixel offset needed to keep this film visible.
      final sameFilm = find.byWidgetPredicate(
        (w) => w is MovieCard && w.id == anchor.id,
      );
      expect(tester.getRect(sameFilm).overlaps(tester.getRect(movies)), isTrue);
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      expect(find.byTooltip('消息').hitTestable(), findsOneWidget);
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = portrait;
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(offset, 1));
      expect(tester.takeException(), isNull);
    },
  );
}
