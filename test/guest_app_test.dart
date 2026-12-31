import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/guest/guest_app.dart';
import 'package:jnext/features/guest/guest_library.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';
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

  for (final (portrait, scale) in [
    (const Size(412, 892), 1.0),
    (const Size(412, 892), 1.4),
    (const Size(800, 1280), 1.0),
  ]) {
    testWidgets(
      'guest rotation holds the centre and both ends $portrait $scale',
      (tester) async {
        await launchGuest(tester, MemoryStore(), size: portrait, scale: scale);
        final cards = find.byType(MovieCard);
        final view = Scrollable.of(tester.element(cards.first));
        final scroll = view.position;
        Future<void> resize(Size size) async {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        Set<String> visible({bool centre = false}) {
          final bounds = tester.getRect(find.byWidget(view.widget));
          return {
            for (final card in tester.widgetList<MovieCard>(cards))
              if (tester
                  .getRect(find.byWidget(card))
                  .overlaps(
                    centre
                        ? Rect.fromCenter(
                            center: bounds.center,
                            width: bounds.width,
                            height: MovieCardLayout.rowGap + 1,
                          )
                        : bounds,
                  ))
                card.id,
          };
        }

        await resize(portrait.flipped);
        expect(scroll.pixels, 0);
        await resize(portrait);
        final middle = scroll.maxScrollExtent * .47;
        scroll.jumpTo(middle);
        await tester.pumpAndSettle();
        final anchor = visible(centre: true);
        expect(anchor, isNotEmpty);
        await resize(portrait.flipped);
        expect(visible().intersection(anchor), isNotEmpty);
        await resize(portrait);
        expect(scroll.pixels, closeTo(middle, .5));

        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();
        final last = visible().last;
        for (final size in [portrait.flipped, portrait]) {
          await resize(size);
          expect(visible(), contains(last));
          expect(scroll.pixels, closeTo(scroll.maxScrollExtent, .5));
        }
        await tester.tap(find.byTooltip('回到顶部'));
        await tester.pumpAndSettle();
        expect(scroll.pixels, 0);
        expect(find.text('大雄兔'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'height changes reuse the guest grid but larger text reflows it',
    (tester) async {
      await launchGuest(tester, MemoryStore());
      SliverGrid grid() => tester.widget(find.byType(SliverGrid).first);
      final initial = grid();
      final scroll = Scrollable.of(tester.element(find.byType(MovieCard).first))
          .position;
      scroll.jumpTo(1400);
      await tester.pumpAndSettle();
      for (final height in [812.0, 892.0]) {
        tester.view.physicalSize = Size(412, height);
        await tester.pumpAndSettle();
        expect(grid(), same(initial));
        expect(scroll.pixels, 1400);
      }
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      await tester.pumpAndSettle();
      expect(grid(), isNot(same(initial)));
      expect(
        (grid().gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        1,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('guest history selection stays current through a rotation', (
    tester,
  ) async {
    final store = MemoryStore();
    await store.visit('Q282456', GuestLibrary.historyKind);
    await launchGuest(tester, store);
    GoRouter.of(tester.element(find.byType(Scaffold).last)).go('/me/history');
    await tester.pumpAndSettle();
    expect(find.byTooltip('历史操作'), findsOneWidget);
    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();
    MovieCard card() => tester.widget(find.byType(MovieCard).last);
    expect(card().selected, isFalse);
    await tester.tap(find.text('大雄兔'));
    await tester.pumpAndSettle();
    expect(card().selected, isTrue);
    tester.view.physicalSize = const Size(892, 412);
    await tester.pumpAndSettle();
    expect(card().selected, isTrue);
    await tester.tap(find.text('取消全选'));
    await tester.pumpAndSettle();
    expect(card().selected, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest grid, details and discovery use the same poster decode', (
    tester,
  ) async {
    await launchGuest(tester, MemoryStore());
    ImageProvider poster() => tester
        .widgetList<Image>(find.byType(Image))
        .map((image) => image.image)
        .whereType<ResizeImage>()
        .firstWhere(
          (image) =>
              image.imageProvider ==
              const AssetImage('assets/guest/posters/Q282456.webp'),
        );
    final grid = poster();
    await tester.tap(find.text('大雄兔'));
    await tester.pumpAndSettle();
    expect(poster(), grid);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('发现').last);
    await tester.pumpAndSettle();
    expect(poster(), grid);
    tester.view.physicalSize = const Size(892, 412);
    await tester.pumpAndSettle();
    expect(poster(), grid);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'single-column credits and collections keep their grids when saved',
    (tester) async {
      await launchGuest(tester, MemoryStore(), scale: 1.4);
      Future<void> saveAndReturn() async {
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        SliverGrid grid() => tester.widget(find.byType(SliverGrid).last);
        final initial = grid();
        for (final action in ['收藏', '取消收藏', '收藏']) {
          await tester.tap(find.byTooltip(action));
          await tester.pumpAndSettle();
          expect(grid(), same(initial));
        }
        expect(find.byTooltip('取消收藏'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      expect(find.text('本片库收录 1 部作品'), findsWidgets);
      await tester.tap(find.text('Alan Marshal'));
      await tester.pumpAndSettle();
      expect(find.text('Alan Marshal'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.namesRoute == true &&
              widget.properties.label == 'Alan Marshal',
        ),
        findsOneWidget,
      );
      expect(find.text('鬼屋惊魂'), findsOneWidget);
      await saveAndReturn();
      await tester.tap(find.text('发现').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('周末，轻松看一部'));
      await saveAndReturn();
      await tester.tap(find.text('收藏').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, '人物'));
      await tester.pumpAndSettle();
      expect(find.text('Alan Marshal'), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, '片单'));
      await tester.pumpAndSettle();
      expect(find.text('周末，轻松看一部'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'guest detail changes keep the home grid while saved films update',
    (tester) async {
      await launchGuest(tester, MemoryStore());
      SliverGrid homeGrid() =>
          tester.widget(find.byType(SliverGrid, skipOffstage: false).first);
      final initial = homeGrid();
      await tester.tap(find.text('大雄兔'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      expect(homeGrid(), same(initial));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏').last);
      await tester.pumpAndSettle();
      expect(find.text('大雄兔'), findsOneWidget);
      await tester.tap(find.text('大雄兔'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('取消收藏'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏电影'), findsOneWidget);
    },
  );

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
