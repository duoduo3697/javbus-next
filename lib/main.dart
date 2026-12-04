import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'features/activation/zip_activation_app.dart';
import 'features/activation/activation_code.dart';
import 'shared/data/local_store.dart';
import 'shared/data/platform_actions.dart';
import 'shared/state/app_state.dart';
import 'features/library/javbus_repository.dart';
import 'features/auth/auth_repository.dart';
import 'features/auth/session_store.dart';
import 'features/forum/forum_read_repository.dart';
import 'features/forum/javbus_forum_repository.dart';
import 'features/forum/forum_write_repository.dart';
import 'features/forum/javbus_forum_write_repository.dart';
import 'features/profile/my_content_repository.dart';
import 'features/profile/javbus_my_content_repository.dart';

Future<void> main() => startJNext();

Future<void> startJNext({String? initialLocation}) async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 160
    ..maximumSizeBytes = 48 * 1024 * 1024;
  final preferences = await SharedPreferences.getInstance();
  final savedTheme = preferences.getString('theme');
  // Updating Android configuration while its splash is visible can dismiss it.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(
      const PlatformActions().syncTheme(
        savedTheme == 'light' || savedTheme == 'dark' ? savedTheme! : 'system',
      ),
    );
  });
  if (preferences.getBool(zipActivationKey) != true) {
    runApp(
      ZipActivationApp(
        preferences: preferences,
        onActivated: () =>
            _startActivated(preferences, initialLocation: initialLocation),
      ),
    );
    return;
  }
  await _startActivated(preferences, initialLocation: initialLocation);
}

Future<void> _startActivated(
  SharedPreferences preferences, {
  String? initialLocation,
}) async {
  final auth = AuthRepository(store: const SecureSessionStore());
  try {
    await auth.initialize();
  } catch (_) {
    auth.status = '安全存储暂不可用，无法恢复会话';
  }
  runApp(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(preferences),
        localStoreProvider.overrideWithValue(SqliteLocalStore()),
        authRepositoryProvider.overrideWithValue(auth),
        myContentRepositoryProvider.overrideWithValue(
          JavbusMyContentRepository(auth),
        ),
        forumWriteRepositoryProvider.overrideWith(
          (ref) =>
              JavbusForumWriteRepository(auth, ref.read(localStoreProvider)),
        ),
        forumReadRepositoryProvider.overrideWith(
          (ref) => JavbusForumRepository(auth.client, auth: auth),
        ),
        catalogProvider.overrideWith((ref) {
          final repository = JavbusCatalogRepository(
            ref.read(localStoreProvider),
            client: auth.client,
            forum: ref.read(forumReadRepositoryProvider),
          );
          return repository;
        }),
      ],
      child: JNextApp(initialLocation: initialLocation),
    ),
  );
}
