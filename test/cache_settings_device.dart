// Offline device fixture. Run only on an isolated test device, then restore lib/main.dart.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/profile/settings_pages.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/data/local_store.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    const PlatformActions().finishLaunch();
  });
  final prefs = await SharedPreferences.getInstance();
  final cache = DiskCache(
    () async => Directory(await const PlatformActions().cacheDirectory()),
    maxBytes: (prefs.getInt('cache.limitGb') ?? 1) * cacheGigabyte,
  );
  runApp(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(SqliteLocalStore()),
        diskCacheProvider.overrideWithValue(cache),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.material(AppTheme.light),
        darkTheme: AppTheme.material(AppTheme.dark),
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              statusBarIconBrightness: dark
                  ? Brightness.light
                  : Brightness.dark,
              systemNavigationBarIconBrightness: dark
                  ? Brightness.light
                  : Brightness.dark,
            ),
            child: FTheme(
              data: dark ? AppTheme.dark : AppTheme.light,
              child: child!,
            ),
          );
        },
        home: const CachePage(),
      ),
    ),
  );
}
