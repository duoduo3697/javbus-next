import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';

void main() {
  for (final size in [
    const Size(412, 892),
    const Size(892, 412),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final actor in [false, true]) {
      testWidgets(
        'actor refresh and film no-refresh policy at $size actor=$actor',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          var refreshes = 0;
          var gate = Completer<void>();
          Future<void> refresh() {
            refreshes++;
            return gate.future;
          }

          final item = CatalogItem(
            id: actor ? 'javbus:actress:fixture' : 'javbus:movie:DEMO-001',
            kind: actor ? ContentKind.actress : ContentKind.movie,
            title: '虚构资料',
            subtitle: '',
            body: '',
            movieInfo: actor
                ? null
                : const MovieInfo(fields: {'识别码': 'DEMO-001'}),
            actressInfo: actor
                ? const ActressInfo(firstWorks: ContentPage([], null))
                : null,
          );
          final theme = actor ? AppTheme.dark : AppTheme.light;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                catalogProvider.overrideWithValue(TestCatalogRepository()),
                preferencesProvider.overrideWithValue(prefs),
                localStoreProvider.overrideWithValue(MemoryStore()),
              ],
              child: MaterialApp(
                theme: AppTheme.material(theme),
                builder: (_, child) => FTheme(data: theme, child: child!),
                home: actor
                    ? ActressDetail(item: item, onRefresh: refresh)
                    : MovieDetail(item: item),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byTooltip('刷新资料'), findsNothing);
          // Actor panes refresh; film details deliberately have no page refresh.
          if (!actor) {
            expect(find.byType(RefreshIndicator), findsNothing);
            await tester.drag(
              find.byType(CustomScrollView),
              const Offset(0, 420),
            );
            await tester.pumpAndSettle();
            expect(refreshes, 0);
          }
          final areas = find.byType(RefreshIndicator).evaluate().length;
          for (var i = 0; i < areas; i++) {
            gate = Completer<void>();
            final area = find.byType(RefreshIndicator).at(i);
            await tester.drag(area, const Offset(0, 420));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            await tester.pump(const Duration(milliseconds: 300));
            expect(refreshes, i + 1);
            expect(find.byType(RefreshProgressIndicator), findsWidgets);
            gate.complete();
            await tester.pumpAndSettle();
          }
          expect(find.text('虚构资料'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
