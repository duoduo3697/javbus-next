import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'unified_search_ui_test.dart' show UnifiedSearchSite, SearchBase;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'discovery_ui_test.dart' show tap;
import 'support.dart';

void main() {
  testWidgets(
    'known source choices load only the selected original detail and return to the previous view',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final site = UnifiedSearchSite();
      final f = (await tester.runAsync(() => supplement(fixture: site)))!;
      final store = MemoryStore(),
          repo = SupplementCatalog(SearchBase(), f.session, MemoryStore());
      addTearDown(repo.dispose);
      await mount(
        tester,
        session: f.session,
        catalog: repo,
        prefs: prefs,
        store: store,
        location: '/search?q=DEMO-001',
      );
      await tap(
        tester,
        find
            .descendant(
              of: find.byType(ItemCard).first,
              matching: find.byType(Text),
            )
            .first,
      );
      expect(
        tester.widget<MovieDetail>(find.byType(MovieDetail)).item.id,
        OrdinaryCatalog.item.id,
      );
      expect(
        site.adapter.calls.where((r) => r.uri.path.endsWith('/normal1')),
        isEmpty,
      );
      await tap(tester, find.byKey(const ValueKey('movie-field-来源')));
      await tap(tester, find.text('JavDB').last);
      expect(
        tester.widget<MovieDetail>(find.byType(MovieDetail)).item.id,
        'javdb:movie:normal1',
      );
      expect(
        site.adapter.calls.where((r) => r.uri.path.endsWith('/normal1')),
        hasLength(1),
      );
      expect(site.adapter.calls.where((r) => r.method != 'GET'), isEmpty);
      GoRouter.of(tester.element(find.byType(MovieDetail))).pop();
      await settle(tester);
      expect(
        tester.widget<MovieDetail>(find.byType(MovieDetail)).item.id,
        OrdinaryCatalog.item.id,
      );
      await tester.runAsync(f.session.logout);
      await settle(tester);
      expect(find.byKey(const ValueKey('movie-field-来源')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
