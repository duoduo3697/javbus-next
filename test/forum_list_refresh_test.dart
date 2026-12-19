import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'forum_list_filters_test.dart' show FilterCatalog;
import 'support.dart';

class RefreshCatalog extends FilterCatalog {
  bool failPins = false;
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) {
    if (query.pinnedOnly && failPins) {
      calls.add(query);
      return Future.error(const CatalogFailure('暂不可用'));
    }
    return super.fetch(query, page, pageUrl: pageUrl);
  }

  int reads({required bool pins}) => calls
      .where((q) => q.board == ForumBoard.discussion && q.pinnedOnly == pins)
      .length;
}

Future<void> mountForum(WidgetTester tester, RefreshCatalog catalog) async {
  tester.view.physicalSize = const Size(412, 892);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(MemoryStore()),
        catalogProvider.overrideWithValue(catalog),
      ],
      child: const JNextApp(initialLocation: '/forum'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'forum pull refresh reloads posts and pins without async setState',
    (tester) async {
      final catalog = RefreshCatalog();
      await mountForum(tester, catalog);
      final posts = catalog.reads(pins: false),
          pins = catalog.reads(pins: true);
      await tester.drag(
        find.byType(RefreshIndicator).first,
        const Offset(0, 500),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(catalog.reads(pins: false), posts + 1);
      expect(catalog.reads(pins: true), pins + 1);
      expect(find.text('虚构筛选结果'), findsOneWidget);
    },
  );

  testWidgets('failed pins retry reloads only pins without async setState', (
    tester,
  ) async {
    final catalog = RefreshCatalog()..failPins = true;
    await mountForum(tester, catalog);
    final posts = catalog.reads(pins: false), pins = catalog.reads(pins: true);
    expect(find.text('置顶暂不可用，点击重试'), findsOneWidget);
    catalog.failPins = false;
    await tester.tap(find.text('置顶暂不可用，点击重试'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(catalog.reads(pins: false), posts);
    expect(catalog.reads(pins: true), pins + 1);
    expect(find.text('置顶暂不可用，点击重试'), findsNothing);
  });
}
