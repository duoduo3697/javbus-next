import 'dart:async';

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
    await tester.tap(find.text('管理').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 项'), findsOneWidget);
    await tester.tap(find.text('移除记录'));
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
    await tester.tap(find.text('移除记录'));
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
      tester.view.physicalSize = const Size(892, 412);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(offset, 1));
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      expect(find.byTooltip('消息').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
