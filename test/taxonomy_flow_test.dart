import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'javbus_test.dart' show FixtureAdapter, body, client, fixture;
import 'support.dart';

FixtureAdapter adapter() => FixtureAdapter((request) {
  final path = request.uri.path;
  if (path == '/genre') return body(fixture('genres'));
  if (path == '/actresses') return body(fixture('actresses'));
  if (path == '/star/alpha') return body(fixture('actress'));
  if (path == '/star/alpha/7') {
    return body(
      '<div id="waterfall"><a class="movie-box" href="/DEMO-003"><img title="新作品"></a></div>',
    );
  }
  if (RegExp(r'^/genre/[^/]+/7$').hasMatch(path)) {
    return body(
      fixture('list').replaceAll('<a id="next" href="/page/7">下一页</a>', ''),
    );
  }
  if (path == '/DEMO-001') {
    return body(fixture('detail').replaceAll('/star/demo-a', '/star/alpha'));
  }
  return body(
    fixture(
      'list',
    ).replaceAll('/page/7', path.startsWith('/genre/') ? '$path/7' : '/page/7'),
  );
});
Future<void> launch(
  WidgetTester tester,
  FixtureAdapter transport, {
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = JavbusCatalogRepository(
    MemoryStore(),
    client: client(transport),
  );
  addTearDown(repo.client.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(repo.store),
        catalogProvider.overrideWithValue(repo),
        catalogMediaLoaderProvider.overrideWithValue(
          (_, _, _) async => throw const CatalogFailure('测试图片不可用'),
        ),
      ],
      child: const JNextApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'real taxonomy routes to scoped films, linked profile and seeded work pagination',
    (tester) async {
      final transport = adapter();
      await launch(tester, transport);
      expect(find.widgetWithText(Tab, '类型'), findsNothing);
      await tester.tap(find.byType(ItemCard).hitTestable().first);
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '影片详情',
        ),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('林间'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('林间'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '演员资料',
        ),
        findsOneWidget,
      );
      expect(
        transport.calls.where((r) => r.uri.path == '/star/alpha'),
        hasLength(1),
      );
      expect(find.text('2000-01-02'), findsOneWidget);
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -2000),
      );
      await tester.pumpAndSettle();
      expect(transport.calls.any((r) => r.uri.path == '/star/alpha/7'), isTrue);
      for (final path in ['/star/alpha', '/star/alpha/7']) {
        expect(
          transport.calls
              .singleWhere((r) => r.uri.path == path)
              .headers['cookie'],
          contains('existmag=mag'),
        );
      }
      expect(find.text('新作品'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(transport.calls.where((r) => r.uri.path == '/genre'), isEmpty);
      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      expect(transport.calls.any((r) => r.uri.path == '/actresses'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('directory cards and real profile fields fit narrow large text', (
    tester,
  ) async {
    await launch(tester, adapter(), scale: 1.6);
    expect(find.widgetWithText(Tab, '类型'), findsNothing);
    await tester.tap(find.text('演员'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ItemCard).hitTestable().first);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == '演员资料',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
