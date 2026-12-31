import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/local_media/local_media_page.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/features/profile/favorites_page.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/features/search/movie_search_results.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';

import 'favorite_sort_test.dart' show SortCatalog;
import 'local_media_categories_test.dart' show file, indexed;
import 'movie_date_groups_test.dart' show movie;
import 'resume_experience_test.dart' show themed;
import 'support.dart' show MemoryStore;
import 'unified_search_test.dart' show SearchLanes;

enum _Page { dates, feed, search, favorites, local }

Future<void> _open(
  WidgetTester tester,
  _Page page,
  Size size,
  double scale, {
  bool singleDates = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({'movieCardGestureHint': true});
  final prefs = await SharedPreferences.getInstance();
  final store = MemoryStore();
  final items = [
    for (var i = 0; i < 60; i++)
      movie(
        'DEMO-${100 + i}',
        '2026-11-${28 - (singleDates ? i % 18 : i ~/ 7)}',
      ),
  ];
  if (page == _Page.favorites) {
    for (final item in items) {
      await store.setFavorite(item.id, true, summary: item);
    }
  }
  final media = page == _Page.local
      ? await indexed([
          for (var i = 0; i < items.length; i++)
            file('demo-${100 + i}.mp4', 'file-${100 + i}'),
        ], store)
      : null;
  final repo = SearchLanes(
    (q, p, u) async => ContentPage(q.filter == null ? items : [], null),
  );
  late final MovieSearchController search;
  if (page == _Page.search) {
    search = MovieSearchController(
      repo,
      'fixture',
      MovieSearchType.censored,
      MovieRange.all,
    )..start();
    addTearDown(search.dispose);
  }
  final child = switch (page) {
    _Page.local => const LocalMediaPage(pendingOnly: true),
    _Page.search => MovieSearchResults(search: search),
    _Page.favorites => const FavoritesPage(),
    _ => ContentFeed(
      query: const FeedQuery(ContentKind.movie),
      fixedMovieRange: MovieRange.all,
      initialPage: ContentPage(items, null),
      groupMoviesByDate: page == _Page.dates,
      movieControls: const SizedBox(height: 36),
    ),
  };
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(
          page == _Page.search ? repo : SortCatalog(items),
        ),
        if (media != null) localMediaProvider.overrideWithValue(media),
        if (media != null) localMediaOwnerProvider.overrideWithValue(null),
      ],
      child: themed(child),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  for (final page in _Page.values) {
    for (final (portrait, scale) in [
      (const Size(412, 892), 1.0),
      (const Size(412, 892), 1.4),
      (const Size(800, 1280), 1.0),
    ]) {
      testWidgets(
        '$page holds the centre and both ends on rotation $portrait $scale',
        (tester) async {
          await _open(tester, page, portrait, scale);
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
            // Allow for the gap between groups, including the date header.
            final region = centre
                ? Rect.fromCenter(
                    center: bounds.center,
                    width: bounds.width,
                    height: 110,
                  )
                : bounds;
            return {
              for (final card in tester.widgetList<MovieCard>(cards))
                if (tester.getRect(find.byWidget(card)).overlaps(region))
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
        },
      );
    }
  }

  testWidgets('single-film dates hold their position across column changes', (
    tester,
  ) async {
    const start = Size(1280, 800);
    await _open(tester, _Page.dates, start, 1, singleDates: true);
    final scroll = Scrollable.of(tester.element(find.byType(MovieCard).first))
        .position;
    for (final fraction in [.31, .47, .58]) {
      final offset = scroll.maxScrollExtent * fraction;
      scroll.jumpTo(offset);
      await tester.pumpAndSettle();
      tester.view.physicalSize = start.flipped;
      await tester.pumpAndSettle();
      tester.view.physicalSize = start;
      await tester.pumpAndSettle();
      expect(scroll.pixels, closeTo(offset, .5));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'local grid reuses measurements on height changes and reflows for large text',
    (tester) async {
      await _open(tester, _Page.local, const Size(412, 892), 1);
      SliverGridDelegate delegate() =>
          tester.widget<SliverGrid>(find.byType(SliverGrid)).gridDelegate;
      final initial = delegate();
      tester.view.physicalSize = const Size(412, 812);
      await tester.pumpAndSettle();
      expect(delegate().shouldRelayout(initial), isFalse);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      await tester.pumpAndSettle();
      expect(delegate().shouldRelayout(initial), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
