import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/library/maker_follows.dart';
import 'package:jnext/features/library/bus_genres.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_test.dart' show MemorySession, authenticated, moviePage;
import 'javbus_test.dart' show body, fixture;
import 'maker_follows_test.dart' show MakerSite, maker;
import 'support.dart';

class MakerReviewSite extends MakerSite {
  bool seriesSelected = true;
  int seriesWrites = 0;
  bool rejectSeries = false;
  @override
  ResponseBody respond(RequestOptions r) {
    if (r.uri.path == '/' && signed(r)) {
      return body(
        '<a href="/member/&mdl=favor&sort=2">发行商</a><a href="/member/&mdl=favor&sort=3">系列</a><a href="/member/&mdl=favor&sort=1">制作商</a><a href="/member.php?mdl=logout">退出</a>${fixture('list')}',
      );
    }
    if (r.uri.path == '/DEMO-001') {
      return body(
        moviePage()
            .replaceFirst(
              'value="studio-opaque" title="收藏"',
              'value="studio-opaque" title="${makerSelected ? '取消收藏' : '收藏'}"',
            )
            .replaceFirst(
              '<div class="info">',
              '<div class="info"><p><span class="header">系列:</span><a href="/series/demo">虚构系列</a><span class="mypointer" value="series-opaque" title="${seriesSelected ? '取消收藏' : '收藏'}"></span></p>',
            ),
      );
    }
    if (r.uri.path.startsWith('/member/') && r.uri.path.contains('sort=3')) {
      if (rejectSeries) return body('unavailable', status: 503);
      return body(
        seriesSelected
            ? '<div id="waterfall"><a class="avatar-box" href="/series/demo"><div class="photo-info"><span>虚构系列<button disabled>有碼</button></span></div></a></div>'
            : '<h4>您目前沒有任何收藏</h4>',
      );
    }
    if (r.uri.path == '/ajax/addfavorite.php' &&
        r.uri.queryParameters['code'] == 'series-opaque') {
      seriesWrites++;
      if (!failBeforeWrite) seriesSelected = !seriesSelected;
      return body('unavailable', status: 503);
    }
    if (r.uri.path.startsWith('/studio/') ||
        r.uri.path.startsWith('/series/') ||
        r.uri.path == '/page/7') {
      return body(
        fixture('list').replaceAll(
          '/page/7',
          r.uri.path.startsWith('/series/')
              ? '/series/demo/7'
              : '/studio/demo/7',
        ),
      );
    }
    return super.respond(r);
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
  await tester.pumpAndSettle();
}

Future<({MakerReviewSite site, ProviderContainer container})> mountMakerLibrary(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final site = MakerReviewSite()..makerSelected = true;
  final auth = (await tester.runAsync(
    () => authenticated(site, MemorySession()),
  ))!;
  addTearDown(auth.dispose);
  final store = MemoryStore();
  final repo = JavbusCatalogRepository(store, client: auth.client);
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      preferencesProvider.overrideWithValue(prefs),
      localStoreProvider.overrideWithValue(store),
      catalogProvider.overrideWithValue(repo),
      loginFavoriteSyncProvider.overrideWith((ref) async => {}),
    ],
  );
  addTearDown(container.dispose);
  await tester.runAsync(() async {
    await container.read(profileProvider.future);
    await container.read(makerFollowsProvider.future);
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const JNextApp(initialLocation: '/'),
    ),
  );
  await settle(tester);
  return (site: site, container: container);
}

void main() {
  testWidgets(
    'choosing a followed maker replaces category scope only after apply',
    (tester) async {
      final (:site, :container) = await mountMakerLibrary(tester);
      await tester.runAsync(
        () => container.read(busGenresProvider.notifier).select({'3': '虚构分类'}),
      );
      await settle(tester);
      await tester.tap(find.byTooltip('筛选影片，已启用1项'));
      await settle(tester);
      await tester.ensureVisible(find.text('虚构制作商'));
      await tester.tap(find.text('虚构制作商'));
      await settle(tester);
      expect(container.read(busGenresProvider).tags, {'3': '虚构分类'});
      await tester.tap(find.byTooltip('关闭筛选'));
      await settle(tester);
      expect(container.read(busGenresProvider).tags, {'3': '虚构分类'});
      expect(
        container.read(makerFollowsProvider).requireValue.selected,
        isNull,
      );
      await tester.tap(find.byTooltip('筛选影片，已启用1项'));
      await settle(tester);
      await tester.ensureVisible(find.text('虚构制作商'));
      await tester.tap(find.text('虚构制作商'));
      await tester.tap(find.text('应用'));
      await settle(tester);
      expect(container.read(busGenresProvider).tags, isEmpty);
      expect(
        container.read(makerFollowsProvider).requireValue.selected,
        'javbus:studio:demo',
      );
      expect(
        site.calls.where((r) => r.uri.path == '/ajax/addfavorite.php'),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'filter-menu pull updates maker and series collections without changing filters or writing',
    (tester) async {
      final (:site, :container) = await mountMakerLibrary(tester);
      await tester.tap(find.byTooltip('筛选影片'));
      await settle(tester);
      expect(find.byTooltip('刷新收藏的制作商'), findsNothing);
      expect(find.byTooltip('刷新收藏的系列'), findsNothing);
      final before = site.calls.toSet();
      final selected = container
          .read(makerFollowsProvider)
          .requireValue
          .selected;
      final scroll = find.byType(SingleChildScrollView).last;
      await tester.dragFrom(
        tester.getTopLeft(scroll) + const Offset(60, 30),
        const Offset(0, 550),
      );
      await settle(tester);
      final fresh = site.calls.where((r) => !before.contains(r)).toList();
      expect(
        fresh.any((r) => r.uri.toString().contains('sort=1')),
        isTrue,
        reason: fresh.map((r) => r.uri.toString()).join('\n'),
      );
      expect(fresh.any((r) => r.uri.toString().contains('sort=3')), isTrue);
      expect(fresh.every((r) => r.method == 'GET'), isTrue);
      expect(
        container.read(makerFollowsProvider).requireValue.selected,
        selected,
      );
      expect(find.text('应用'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'maker picker filters by prefix, selects stable studio ID, edits alias and returns to same feed',
    (tester) async {
      final fixture = await mountMakerLibrary(tester);
      final site = fixture.site, container = fixture.container;
      await tester.tap(find.byTooltip('筛选影片'));
      await settle(tester);
      await tester.ensureVisible(find.textContaining('虚构制作商').first);
      await settle(tester);
      expect(find.text('虚构制作商'), findsOneWidget);
      await tester.tap(find.text('虚构制作商'));
      await settle(tester);
      expect(site.calls.any((r) => r.uri.path == '/studio/demo'), isFalse);
      await tester.tap(find.text('应用'));
      await settle(tester);
      expect(site.calls.any((r) => r.uri.path == '/studio/demo'), isTrue);
      expect(
        container.read(makerFollowsProvider).requireValue.selected,
        maker.id,
      );
      expect(find.text('虚构制作商'), findsNothing);
      await tester.tap(find.byTooltip('筛选影片，已启用1项'));
      await settle(tester);
      await tester.ensureVisible(find.textContaining('虚构制作商').first);
      await settle(tester);
      await tester.ensureVisible(find.byTooltip('修改显示名').first);
      await tester.tap(find.byTooltip('修改显示名').first);
      await settle(tester);
      await tester.enterText(find.byType(TextFormField), '我的厂牌');
      await tester.tap(find.text('保存'));
      await settle(tester);

      expect(find.text('我的厂牌 · DEMO'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭筛选'));
      await settle(tester);
      expect(find.text('制作商：我的厂牌'), findsOneWidget);
      await tester.tap(find.byType(ItemCard).hitTestable().first);
      await settle(tester);
      await tester.scrollUntilVisible(
        find.byTooltip('取消收藏制作商'),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byTooltip('取消收藏制作商'));
      await settle(tester);
      expect(site.makerSelected, isFalse);
      expect(site.makerWrites, 1);
      expect(find.byTooltip('收藏制作商'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets(
      'unified filters apply range and series once, cancel and reset at $size',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        final fixture = await mountMakerLibrary(tester, size: size, scale: 1.3);
        final site = fixture.site, container = fixture.container;
        await tester.tap(find.byTooltip('筛选影片'));
        await settle(tester);
        expect(find.text('收藏的制作商'), findsOneWidget);
        expect(find.text('收藏的系列'), findsOneWidget);
        await tester.tap(find.text('全部影片').last);
        await tester.ensureVisible(find.text('虚构系列'));
        await settle(tester);
        await tester.tap(find.text('虚构系列'));
        await settle(tester);
        expect(
          container.read(makerFollowsProvider).requireValue.selected,
          isNull,
        );
        expect(container.read(movieRangeProvider), MovieRange.magnet);
        await tester.tap(find.text('应用'));
        await settle(tester);
        expect(
          container.read(makerFollowsProvider).requireValue.selected,
          'javbus:series:demo',
        );
        expect(container.read(movieRangeProvider), MovieRange.all);
        final calls = site.calls
            .where((r) => r.uri.path == '/series/demo')
            .toList();
        expect(calls, hasLength(1));
        expect(calls.single.headers['cookie'], contains('existmag=all'));
        expect(find.text('全部影片'), findsOneWidget);
        expect(find.text('系列：虚构系列'), findsOneWidget);
        expect(
          tester
              .widget<ContentFeed>(find.byType(ContentFeed))
              .groupMoviesByDate,
          isFalse,
        );
        final semantics = tester
            .getSemantics(find.byTooltip('筛选影片，已启用2项'))
            .getSemanticsData();
        expect(semantics.label, contains('筛选影片'));
        expect(semantics.value, contains('2 项条件'));
        await tester.tap(find.byTooltip('筛选影片，已启用2项'));
        await settle(tester);
        await tester.ensureVisible(find.textContaining('虚构制作商').first);
        await settle(tester);
        await tester.tap(find.text('虚构制作商'));
        await settle(tester);
        await tester.tap(find.byTooltip('关闭筛选'));
        await settle(tester);
        expect(
          container.read(makerFollowsProvider).requireValue.selected,
          'javbus:series:demo',
        );
        if (size.width > 1000) {
          await tester.tap(find.text('重置'));
        } else {
          await tester.tap(find.byTooltip('筛选影片，已启用2项'));
          await settle(tester);
          await tester.tap(find.text('重置').last);
          await tester.tap(find.text('应用'));
        }
        await settle(tester);
        expect(
          container.read(makerFollowsProvider).requireValue.selected,
          isNull,
        );
        expect(container.read(movieRangeProvider), MovieRange.magnet);
        expect(find.byTooltip('筛选影片'), findsOneWidget);
        expect(
          tester
              .widget<ContentFeed>(find.byType(ContentFeed))
              .groupMoviesByDate,
          isTrue,
        );
        expect(tester.takeException(), isNull);
        semanticsHandle.dispose();
      },
    );
  }
  testWidgets(
    'alias actions remain reachable above landscape keyboard with large text',
    (tester) async {
      await mountMakerLibrary(tester, size: const Size(844, 390), scale: 1.3);
      addTearDown(tester.view.resetViewInsets);
      await tester.tap(find.byTooltip('筛选影片'));
      await settle(tester);
      await tester.ensureVisible(find.text('收藏的系列'));
      await tester.ensureVisible(find.text('虚构系列'));
      await settle(tester);
      await tester.tap(find.text('虚构系列'));
      await settle(tester);
      await tester.ensureVisible(find.byTooltip('修改显示名').first);
      await tester.tap(find.byTooltip('修改显示名').first);
      await settle(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(find.text('保存').hitTestable(), findsOneWidget);
      expect(find.text('取消').hitTestable(), findsOneWidget);
      expect(
        tester.getRect(find.byType(TextFormField)).bottom,
        lessThanOrEqualTo(tester.getRect(find.text('保存')).top + 8),
      );
      await tester.tap(find.text('取消'));
      tester.view.resetViewInsets();
      await settle(tester);
      expect(tester.takeException(), isNull);
    },
  );
}
