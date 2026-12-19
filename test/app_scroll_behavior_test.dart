import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'app_test.dart' show launch, CountingCatalog;
import 'guest_app_test.dart' show launchGuest;
import 'support.dart';

ScrollableState verticalList(WidgetTester tester) => tester
    .stateList<ScrollableState>(find.byType(Scrollable))
    .firstWhere((state) => state.position.axis == Axis.vertical);

void expectNoBoundaryEffect() {
  expect(
    find.byType(StretchingOverscrollIndicator, skipOffstage: false),
    findsNothing,
  );
  expect(
    find.byType(GlowingOverscrollIndicator, skipOffstage: false),
    findsNothing,
  );
}

Future<void> holdBoundary(
  WidgetTester tester,
  ScrollableState list, {
  required bool leading,
}) async {
  list.position.jumpTo(
    leading ? list.position.minScrollExtent : list.position.maxScrollExtent,
  );
  await tester.pumpAndSettle();
  final viewport = tester.getRect(find.byWidget(list.widget));
  final start = Offset(
    viewport.center.dx,
    leading ? viewport.top + 80 : viewport.bottom - 100,
  );
  final gesture = await tester.startGesture(start);
  try {
    await gesture.moveBy(Offset(0, leading ? 30 : -30));
    await tester.pump();
    await gesture.moveBy(Offset(0, leading ? 350 : -350));
    await tester.pump(const Duration(milliseconds: 200));
    expectNoBoundaryEffect();
    expect(
      list.position.pixels,
      leading ? list.position.minScrollExtent : list.position.maxScrollExtent,
    );
  } finally {
    await gesture.up();
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('site film feed keeps pull refresh without boundary effects', (
    tester,
  ) async {
    final repository = CountingCatalog();
    await launch(tester, repository: repository);
    final before = repository.requests.values.fold(0, (a, b) => a + b);
    final list = verticalList(tester);
    await holdBoundary(tester, list, leading: true);
    expect(repository.requests.values.fold(0, (a, b) => a + b), before + 1);
    await holdBoundary(tester, list, leading: false);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pushed populated film history inherits both boundary rules', (
    tester,
  ) async {
    final repository = CountingCatalog(), store = MemoryStore();
    for (final item in repository.items.take(16)) {
      await store.visit(item.id, 'movie', summary: item);
    }
    await launch(tester, repository: repository, store: store);
    final context = tester.element(find.byType(ContentFeed).first);
    final router = GoRouter.of(context);
    router.push('/me/history');
    await tester.pumpAndSettle();
    expect(find.text('浏览历史'), findsOneWidget);
    final list = verticalList(tester);
    expect(list.position.maxScrollExtent, greaterThan(0));
    await holdBoundary(tester, list, leading: true);
    await holdBoundary(tester, list, leading: false);
    router.pop();
    await tester.pumpAndSettle();
    expectNoBoundaryEffect();
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest film grid and collection route inherit boundary rules', (
    tester,
  ) async {
    await launchGuest(tester, MemoryStore());
    await holdBoundary(tester, verticalList(tester), leading: true);
    await holdBoundary(tester, verticalList(tester), leading: false);
    await tester.tap(find.text('发现').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('周末，轻松看一部'));
    await tester.pumpAndSettle();
    // The collection contains a non-scrollable grid inside a real outer list.
    final list = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere(
          (state) =>
              state.position.axis == Axis.vertical &&
              state.position.physics is! NeverScrollableScrollPhysics,
        );
    await holdBoundary(tester, list, leading: true);
    await holdBoundary(tester, list, leading: false);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS retains platform bouncing physics', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await launchGuest(tester, MemoryStore());
    final list = verticalList(tester);
    final chain = <ScrollPhysics>[];
    for (ScrollPhysics? p = list.position.physics; p != null; p = p.parent) {
      chain.add(p);
    }
    expect(chain.whereType<BouncingScrollPhysics>(), hasLength(1));
    expectNoBoundaryEffect();
  });
}
