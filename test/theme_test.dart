import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.jnext/actions');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'theme changes persist and synchronize all three native modes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'syncTheme');
            calls.add(call.arguments as String);
            return null;
          });
      final container = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(preferences)],
      );
      addTearDown(container.dispose);
      expect(container.read(themeProvider), ThemeMode.system);
      for (final mode in [ThemeMode.light, ThemeMode.dark, ThemeMode.system]) {
        await container.read(themeProvider.notifier).select(mode);
        expect(container.read(themeProvider), mode);
        expect(preferences.getString('theme'), mode.name);
        expect(calls.last, mode.name);
      }
      expect(calls, ['light', 'dark', 'system']);
    },
  );

  test(
    'native failure preserves the saved and visible Flutter theme',
    () async {
      SharedPreferences.setMockInitialValues({'theme': 'light'});
      final preferences = await SharedPreferences.getInstance();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(code: 'theme_failed');
          });
      final container = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(preferences)],
      );
      addTearDown(container.dispose);
      expect(container.read(themeProvider), ThemeMode.light);
      await container.read(themeProvider.notifier).select(ThemeMode.dark);
      expect(container.read(themeProvider), ThemeMode.dark);
      expect(preferences.getString('theme'), 'dark');
      final restored = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(preferences)],
      );
      addTearDown(restored.dispose);
      expect(restored.read(themeProvider), ThemeMode.dark);
    },
  );
}
