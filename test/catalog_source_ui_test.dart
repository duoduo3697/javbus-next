import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'db_actor_favorites_test.dart' show ActorCollectionSite;
import 'discovery_ui_test.dart' show tap;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';

class SourceCatalog extends OrdinaryCatalog {
  static const actor = CatalogItem(
    id: 'javbus:actress:person',
    kind: ContentKind.actress,
    title: '虚构演员',
    subtitle: '',
    body: '',
  );
  static const movie = CatalogItem(
    id: 'javbus:movie:DEMO-001',
    kind: ContentKind.movie,
    title: '原有影片',
    subtitle: '',
    body: '',
    movieCode: 'DEMO-001',
    movieInfo: MovieInfo(fields: {'发行日期': '2026-12-01'}),
  );
  @override
  CatalogItem? find(String id) => id == actor.id
      ? actor
      : id == movie.id
      ? movie
      : null;
}

void main() {
  for (final size in [const Size(360, 800), const Size(1280, 800)]) {
    testWidgets(
      'source tags and movie field follow live supplement state at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({
          'theme': size.width > 800 ? 'dark' : 'light',
        });
        final prefs = await SharedPreferences.getInstance();
        final f = (await tester.runAsync(
          () => supplement(fixture: ActorCollectionSite()),
        ))!;
        final store = MemoryStore();
        final repo = SupplementCatalog(SourceCatalog(), f.session, store);
        addTearDown(repo.dispose);
        await mount(
          tester,
          session: f.session,
          catalog: repo,
          prefs: prefs,
          store: store,
        );
        await tap(tester, find.widgetWithText(Tab, '有码'));
        expect(find.widgetWithText(ContentTag, 'Bus'), findsWidgets);
        await tap(tester, find.text('原有影片'));
        expect(find.text('来源'), findsOneWidget);
        expect(find.text('JavBus'), findsOneWidget);
        var router = GoRouter.of(tester.element(find.byType(MovieDetail)));
        router.pop();
        await settle(tester);
        await tap(tester, find.text('FC2'));
        expect(find.widgetWithText(ContentTag, 'DB'), findsWidgets);
        await tap(tester, find.text('虚构影片').first);
        expect(find.text('来源'), findsOneWidget);
        expect(find.text('JavDB'), findsOneWidget);
        router = GoRouter.of(tester.element(find.byType(MovieDetail)));
        await tester.runAsync(f.session.logout);
        await settle(tester);
        expect(find.text('来源'), findsNothing);
        expect(find.text('JavDB'), findsNothing);
        router.go('/');
        await settle(tester);
        expect(find.widgetWithText(ContentTag, 'Bus'), findsNothing);
        expect(find.widgetWithText(ContentTag, 'DB'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'DB actor add/remove shares actor tab while keeping same-name Bus record independent',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final site = ActorCollectionSite();
      final f = (await tester.runAsync(() => supplement(fixture: site)))!;
      final store = MemoryStore();
      final repo = SupplementCatalog(SourceCatalog(), f.session, store);
      addTearDown(repo.dispose);
      await store.setFavorite(
        SourceCatalog.actor.id,
        true,
        summary: SourceCatalog.actor,
      );
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
        location: '/item/javdb:actress:person:4',
      );
      await tap(tester, find.byTooltip('收藏'));
      expect(site.selected, true);
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      GoRouter.of(tester.element(find.byType(ActressDetail))).go('/favorites');
      await settle(tester);
      await tap(tester, find.widgetWithText(Tab, '演员'));
      expect(find.byType(ItemCard), findsNWidgets(2));
      expect(find.widgetWithText(ContentTag, 'Bus'), findsOneWidget);
      expect(find.widgetWithText(ContentTag, 'DB'), findsOneWidget);
      final db = find.byWidgetPredicate(
        (w) => w is ItemCard && w.item.id.startsWith('javdb:actress:'),
      );
      await tap(tester, db);
      await tap(tester, find.byTooltip('取消收藏'));
      expect(site.selected, false);
      expect(await store.favorites(owner: f.session.owner!), isEmpty);
      expect(await store.favorites(), contains(SourceCatalog.actor.id));
      expect(site.writes, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
