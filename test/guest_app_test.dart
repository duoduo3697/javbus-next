import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/guest/guest_app.dart';
import 'package:jnext/features/javdb/supplement_page.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';

Future<void> launchGuest(
  WidgetTester tester,
  MemoryStore store, {
  Size size = const Size(412, 892),
  bool dark = false,
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({'theme': dark ? 'dark' : 'light'});
  final prefs = await SharedPreferences.getInstance();
  rootBundle.evict('assets/guest/catalog.json');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
      ],
      child: const GuestApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(402, 874), const Size(820, 1180)]) {
    testWidgets(
      'guest settings open supplement and return through settings $size',
      (tester) async {
        await launchGuest(tester, MemoryStore(), size: size);
        await tester.tap(find.text('我的').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('账号与设置'));
        await tester.pumpAndSettle();
        expect(find.text('设置'), findsOneWidget);
        await tester.tap(find.text('补充资源'));
        await tester.pumpAndSettle();
        expect(find.byType(SupplementPage), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(SupplementPage), findsNothing);
        expect(find.text('设置'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(Tab, '影册'), findsOneWidget);
        expect(find.byTooltip('账号与设置'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'guest My keeps its album and offers local films without site metadata',
    (tester) async {
      await launchGuest(tester, MemoryStore());
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Tab, '影册'), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, '本地'));
      await tester.pumpAndSettle();
      expect(find.text('已匹配影片 · 0 部影片'), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, '本地'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('未匹配影片'));
      await tester.pumpAndSettle();
      expect(find.text('未匹配影片 · 0 个文件'), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, '影册'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, '本地'));
      await tester.pumpAndSettle();
      expect(find.text('未匹配影片 · 0 个文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [
    const Size(412, 892),
    const Size(892, 412),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets('guest browsing and personal pages fit $size dark=$dark', (
        tester,
      ) async {
        await launchGuest(
          tester,
          MemoryStore(),
          size: size,
          dark: dark,
          scale: size.width < 500 ? 1.3 : 1,
        );
        expect(find.text('大雄兔'), findsOneWidget);
        expect(find.text('演员'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('发现').last);
        await tester.pumpAndSettle();
        expect(find.text('从一份片单开始'), findsNothing);
        expect(find.text('周末，轻松看一部'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('我的').last);
        await tester.pumpAndSettle();
        expect(find.text('我的影册'), findsNothing);
        expect(find.text('收藏、评分和笔记仅保存在本机，不会发布到网站'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'search, favorite, rating and note are usable and survive app recreation',
    (tester) async {
      final store = MemoryStore();
      store.saved.add('javbus:movie:legacy');
      await launchGuest(tester, store);
      await tester.tap(find.text('大雄兔'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byTooltip('4 星'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byTooltip('4 星'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('写笔记'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('写笔记'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '这是保存在本机的笔记。');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('这是保存在本机的笔记。'), findsOneWidget);
      expect(store.saved, {'javbus:movie:legacy'});
      expect(store.values['cinema/entry/Q282456'], contains('这是保存在本机的笔记。'));
      final router = GoRouter.of(tester.element(find.byType(Scaffold).last));
      router.go('/favorites');
      await tester.pumpAndSettle();
      expect(find.text('大雄兔'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await launchGuest(tester, store);
      final again = GoRouter.of(tester.element(find.byType(Scaffold).last));
      again.go('/me/notes');
      await tester.pumpAndSettle();
      expect(find.text('这是保存在本机的笔记。'), findsOneWidget);
      again.go('/search');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '不存在的电影xyz');
      await tester.pumpAndSettle();
      expect(find.text('没有找到相关作品'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'site deep links cannot open private data or site repositories in guest mode',
    (tester) async {
      final store = MemoryStore();
      store.values['catalog-summary/javbus:movie:legacy'] =
          '{"title":"private cached film"}';
      await launchGuest(tester, store);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).last));
      for (final path in [
        '/item/javbus:movie:legacy',
        '/post/javbus:post:123',
        '/space/42',
        '/me/messages',
        '/me/drafts',
      ]) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(find.text('此页面需要有效登录'), findsOneWidget);
        expect(find.text('private cached film'), findsNothing);
        expect(tester.takeException(), isNull);
      }
      expect(
        store.values['catalog-summary/javbus:movie:legacy'],
        contains('private cached film'),
      );
    },
  );
}
