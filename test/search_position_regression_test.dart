import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/features/search/movie_search_results.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'resume_experience_test.dart' show themed;
import 'unified_search_test.dart' show film, SearchLanes;
import 'support.dart' show MemoryStore;

void main() {
  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets(
      'late exact matches preserve visible grid row and detail return at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({'movieCardGestureHint': true});
        final prefs = await SharedPreferences.getInstance();
        final initial = [
          for (var i = 0; i < 60; i++) film('javbus:movie:$i', 'DEMO-$i'),
        ];
        final items = ValueNotifier(initial);
        final scroll = ScrollController();
        addTearDown(items.dispose);
        addTearDown(scroll.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              preferencesProvider.overrideWithValue(prefs),
              localStoreProvider.overrideWithValue(MemoryStore()),
            ],
            child: themed(
              ValueListenableBuilder<List<CatalogItem>>(
                valueListenable: items,
                builder: (context, rows, _) => CustomScrollView(
                  controller: scroll,
                  slivers: [
                    ItemGrid(
                      items: rows,
                      preserveVisibleItem: true,
                      resizeAnchor: const MovieGridAnchor(),
                      onOpen: (_) {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (context) => Scaffold(
                              body: TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('返回结果'),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        scroll.jumpTo(1000);
        await tester.pumpAndSettle();
        final visible =
            find
                    .byType(ItemCard)
                    .evaluate()
                    .where((e) {
                      final r = e.findRenderObject()! as RenderBox;
                      final y = r.localToGlobal(Offset.zero).dy;
                      return y >= 0 && y < size.height;
                    })
                    .first
                    .widget
                as ItemCard;
        Finder anchor() => find.byWidgetPredicate(
          (w) => w is ItemCard && w.item.id == visible.item.id,
        );
        final before = tester.getTopLeft(anchor()).dy;
        // Two full rows arriving ahead of existing results must not move the reader.
        final columns = size.width > 600 ? 6 : 2;
        items.value = [
          for (var i = 0; i < columns * 2; i++)
            film('javdb:movie:new$i', 'EXACT-$i'),
          ...initial,
        ];
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(anchor()).dy, closeTo(before, .1));
        await tester.tap(anchor());
        await tester.pumpAndSettle();
        items.value = [
          for (var i = 0; i < columns * 2; i++)
            film('javdb:movie:late$i', 'LATE-$i'),
          ...items.value,
        ];
        await tester.pumpAndSettle();
        await tester.tap(find.text('返回结果'));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(anchor()).dy, closeTo(before, .1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'one failed lane does not block automatic pagination of a healthy lane',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SearchLanes((q, page, _) async {
        if (q.filter != null) throw const CatalogNetworkFailure('fixture');
        return ContentPage([
          for (var i = 0; i < 16; i++)
            film('javbus:movie:$page-$i', 'DEMO-$page-$i'),
        ], page == 0 ? 1 : null);
      });
      final search = MovieSearchController(
        repo,
        'fixture',
        MovieSearchType.censored,
        MovieRange.all,
      )..start();
      addTearDown(search.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogProvider.overrideWithValue(repo),
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(MemoryStore()),
          ],
          child: themed(MovieSearchResults(search: search)),
        ),
      );
      await tester.pumpAndSettle();
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c.$1.filter == null).map((c) => c.$2), [
        0,
        1,
      ]);
      expect(repo.calls.where((c) => c.$1.filter != null), hasLength(1));
      expect(
        tester.widget<ItemGrid>(find.byType(ItemGrid)).items,
        hasLength(32),
      );
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('部分来源连接失败'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
