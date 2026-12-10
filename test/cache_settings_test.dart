import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/profile/settings_pages.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'profile_test.dart' show TestPlatform;
import 'support.dart';

Future<SharedPreferences> showCacheSettings(
  WidgetTester tester, {
  bool dark = false,
  double scale = 1,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        platformActionsProvider.overrideWithValue(TestPlatform()),
        localStoreProvider.overrideWithValue(MemoryStore()),
      ],
      child: MaterialApp(
        theme: AppTheme.material(dark ? AppTheme.dark : AppTheme.light),
        builder: (_, child) => MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: FTheme(
          data: dark ? AppTheme.dark : AppTheme.light,
          child: const CachePage(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return prefs;
}

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'cache settings ten stops, text scaling and save at $size dark=$dark',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final prefs = await showCacheSettings(tester, dark: dark, scale: 1.3);
          final slider = tester.widget<FSlider>(find.byType(FSlider));
          expect(slider.marks.length, 10);
          expect(find.text('1 GB'), findsNWidgets(2));
          final track = find
              .descendant(
                of: find.byType(FSlider),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is GestureDetector &&
                      widget.onHorizontalDragUpdate != null,
                ),
              )
              .first;
          await tester.ensureVisible(track);
          await tester.drag(track, const Offset(600, 0));
          await tester.pumpAndSettle();
          expect(prefs.getInt('cache.limitGb'), 10);
          expect(find.text('10 GB'), findsWidgets);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
