import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/features/javdb/supplement_favorite_button.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/favorite_icon.dart';
import 'package:jnext/shared/widgets/filter_panel.dart';
import 'package:jnext/shared/widgets/filter_summary.dart';

import 'app_test.dart' show launch;
import 'actor_work_filters_test.dart' show mountActorFilters;
import 'fixture_catalog.dart';
import 'support.dart';
import 'db_actor_favorites_test.dart' show ActorCollectionSite;
import 'supplement_test.dart' show supplement;
import 'supplement_ui_test.dart' show mount;
import 'javdb_test.dart' show jsonBody;

class ActorCatalog extends FixtureCatalogRepository {
  ActorCatalog(this.name, {this.actorId = id});
  final String name;
  final String actorId;
  static const id = 'javbus:actress:fixture';
  @override
  CatalogItem? find(String id) => id == actorId
      ? CatalogItem(
          id: id,
          kind: ContentKind.actress,
          title: name,
          subtitle: '',
          body: '',
        )
      : super.find(id);
}

class PendingFavorites extends MemoryStore {
  Completer<void>? pending;
  int writes = 0;
  @override
  Future<void> setFavorite(
    String id,
    bool value, {
    String owner = 'javbus:guest',
    CatalogItem? summary,
    String? postFavoriteId,
  }) async {
    writes++;
    await pending?.future;
    return super.setFavorite(
      id,
      value,
      owner: owner,
      summary: summary,
      postFavoriteId: postFavoriteId,
    );
  }
}

Future<void> mountBusActor(
  WidgetTester tester, {
  Size size = const Size(412, 892),
  double scale = 1,
  String name = '虚构演员',
  MemoryStore? store,
  String id = ActorCatalog.id,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await launch(
    tester,
    size: size,
    repository: ActorCatalog(name, actorId: id),
    store: store,
  );
  GoRouter.of(tester.element(find.byType(ContentFeed).first)).push('/item/$id');
  await tester.pumpAndSettle();
}

Finder get actorFavorite => find.descendant(
  of: find.byKey(const ValueKey('actor-name-actions')),
  matching: find.byType(FavoriteButton),
);

void main() {
  for (final suffix in ['', ':3']) {
    testWidgets(
      'FC2 actor edits its existing range without changing regular films (suffix=$suffix)',
      (tester) async {
        await mountBusActor(tester, id: 'javdb:actress:fixture$suffix');
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ActressDetail)),
        );
        await tester.tap(find.byTooltip('筛选影片'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('已有磁力'));
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();
        expect(container.read(fc2MovieRangeProvider), MovieRange.magnet);
        expect(container.read(movieRangeProvider), MovieRange.magnet);
        expect(container.read(dbMovieRangeProvider), MovieRange.all);
        await tester.tap(find.text('重置'));
        await tester.pumpAndSettle();
        expect(container.read(fc2MovieRangeProvider), MovieRange.all);
      },
    );
  }
  testWidgets(
    'DB actor keeps an in-flight collection across responsive reparenting',
    (tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final site = ActorCollectionSite();
      final f = (await tester.runAsync(() => supplement(fixture: site)))!;
      final store = MemoryStore();
      final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
        location: '/item/javdb:actress:person:0',
      );
      final offset = site.adapter.calls.length;
      site.pendingWrite = Completer<ResponseBody>();
      await tester.tap(actorFavorite);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final icon = find.descendant(
        of: actorFavorite,
        matching: find.byType(FavoriteIcon),
      );
      expect(tester.widget<FavoriteIcon>(icon).busy, isTrue);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<FavoriteIcon>(icon).busy, isTrue);
      await tester.tap(actorFavorite);
      expect(site.writes, 1);
      site.pendingWrite!.complete(jsonBody({}));
      await tester.pumpAndSettle();
      expect(tester.widget<FavoriteIcon>(icon).selected, isTrue);
      final calls = site.adapter.calls
          .skip(offset)
          .where((r) => r.uri.path.startsWith('/api/v1/actors/person'))
          .map((r) => r.method)
          .toList();
      expect(calls, ['GET', 'POST', 'GET']);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'actor favorite keeps confirmed state, busy guard and 48dp target at 20dp',
    (tester) async {
      final store = PendingFavorites();
      await mountBusActor(tester, store: store);
      expect(tester.getSize(actorFavorite), const Size(48, 48));
      final icon = find.descendant(
        of: actorFavorite,
        matching: find.byType(FavoriteIcon),
      );
      expect(tester.widget<FavoriteIcon>(icon).size, 20);
      expect(tester.widget<FavoriteIcon>(icon).selected, isFalse);
      store.pending = Completer<void>();
      await tester.tap(actorFavorite);
      await tester.pump();
      expect(tester.widget<FavoriteIcon>(icon).busy, isTrue);
      expect(tester.widget<FavoriteIcon>(icon).selected, isFalse);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<FavoriteIcon>(icon).busy, isTrue);
      await tester.tap(actorFavorite);
      expect(store.writes, 1);
      store.pending!.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<FavoriteIcon>(icon).selected, isTrue);
      store.pending = null;
      store.failWrites = true;
      await tester.tap(actorFavorite);
      await tester.pumpAndSettle();
      expect(tester.widget<FavoriteIcon>(icon).selected, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Bus actor range draft cancel reset and apply keep one summary', (
    tester,
  ) async {
    await mountBusActor(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ActressDetail)),
    );
    final summary = find.descendant(
      of: find.byType(ActressDetail),
      matching: find.byType(FilterSummary, skipOffstage: false),
      skipOffstage: false,
    );
    expect(tester.getSize(summary).height, 0);
    await tester.tap(find.byTooltip('筛选影片'));
    await tester.pumpAndSettle();
    expect(find.byType(FilterPanel), findsOneWidget);
    await tester.tap(find.text('全部影片'));
    await tester.tap(find.byTooltip('关闭筛选'));
    await tester.pumpAndSettle();
    expect(container.read(movieRangeProvider), MovieRange.magnet);
    await tester.tap(find.byTooltip('筛选影片'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部影片'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(container.read(movieRangeProvider), MovieRange.all);
    expect(find.text('全部影片'), findsOneWidget);
    expect(find.byType(MovieRangeSelect), findsNothing);
    await tester.tap(find.byTooltip('筛选影片'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(FilterPanel), matching: find.text('重置')),
    );
    await tester.tap(find.byTooltip('关闭筛选'));
    await tester.pumpAndSettle();
    expect(container.read(movieRangeProvider), MovieRange.all);
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(container.read(movieRangeProvider), MovieRange.magnet);
    expect(tester.getSize(summary).height, 0);
  });

  testWidgets(
    'DB actor passes the actor icon size through its existing remote control',
    (tester) async {
      await mountActorFilters(tester);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(FavoriteButton),
        ),
        findsNothing,
      );
      expect(
        tester
            .widget<SupplementFavoriteButton>(
              find.byType(SupplementFavoriteButton),
            )
            .iconSize,
        20,
      );
      expect(
        tester
            .widget<FavoriteIcon>(
              find.descendant(
                of: actorFavorite,
                matching: find.byType(FavoriteIcon),
              ),
            )
            .size,
        20,
      );
    },
  );

  for (final size in [const Size(320, 700), const Size(1280, 800)]) {
    testWidgets(
      'long actor name keeps a single visible favorite at $size font1.6',
      (tester) async {
        await mountBusActor(
          tester,
          size: size,
          scale: 1.6,
          name: '虚构的较长演员名字与别名',
        );
        expect(actorFavorite, findsOneWidget);
        expect(tester.getSize(actorFavorite), const Size(48, 48));
        expect(
          tester.getRect(actorFavorite).right,
          lessThanOrEqualTo(size.width),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
