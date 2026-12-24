import 'dart:async';
import 'dart:io';

export 'features/backup/backup_background.dart' show backupBackgroundMain;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/launch_ready.dart';
import 'shared/widgets/launch_mark.dart';
import 'app/session_gate.dart';
import 'app/startup_profile_gate.dart';
import 'app/theme.dart';
import 'app/scroll_behavior.dart';
import 'features/guest/guest_app.dart';
import 'features/activation/zip_activation_app.dart';
import 'features/activation/activation_code.dart';
import 'shared/data/local_store.dart';
import 'shared/data/disk_cache.dart';
import 'shared/data/site_links.dart';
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
import 'features/javdb/supplement_session.dart';
import 'features/javdb/supplement_state.dart';
import 'features/javdb/supplement_catalog.dart';
import 'shared/data/catalog.dart';

Future<void> main() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Noto Emoji',
    ], await rootBundle.loadString('assets/licenses/NotoEmoji-OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Shizuku API 13.1.5',
    ], await rootBundle.loadString('assets/licenses/shizuku-api-LICENSE.txt'));
    yield LicenseEntryWithLineBreaks([
      'javdb-cli protocol (Dart port)',
    ], await rootBundle.loadString('assets/licenses/javdb-cli-LICENSE.txt'));
  });
  return startJNext();
}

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
      LaunchReady(
        child: ZipActivationApp(
          preferences: preferences,
          onActivated: () =>
              _startActivated(preferences, initialLocation: initialLocation),
        ),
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
  final localStore = SqliteLocalStore();
  final supplement = SupplementSession();
  unawaited(supplement.initialize());
  final siteLinks = SiteLinks(preferences, auth.client);
  final cache = DiskCache(
    () async => Directory(await const PlatformActions().cacheDirectory()),
    maxBytes:
        (preferences.getInt('cache.limitGb') ?? 1).clamp(1, 10) * cacheGigabyte,
  );
  final restoringSession = auth.user != null;
  CatalogRepository catalog(Ref ref, {bool forum = false}) {
    final base = JavbusCatalogRepository(
      localStore,
      client: auth.client,
      forum: forum ? ref.read(forumReadRepositoryProvider) : null,
      selectedRange: () => ref.read(movieRangeProvider),
      cache: cache,
      observePage: siteLinks.observe,
    );
    final repo = SupplementCatalog(
      base,
      supplement,
      localStore,
      cache: cache,
      actorRange: (fc2) =>
          ref.read(fc2 ? fc2MovieRangeProvider : movieRangeProvider),
    );
    ref.onDispose(repo.dispose);
    return repo;
  }

  runApp(
    SessionGate(
      auth: auth,
      guest: () => ProviderScope(
        key: const ValueKey('guest-mode'),
        overrides: [
          preferencesProvider.overrideWithValue(preferences),
          localStoreProvider.overrideWithValue(localStore),
          diskCacheProvider.overrideWithValue(cache),
          authRepositoryProvider.overrideWithValue(auth),
          supplementSessionProvider.overrideWithValue(supplement),
          catalogProvider.overrideWith((ref) => catalog(ref)),
        ],
        child: const LaunchReady(child: GuestApp()),
      ),
      waiting: () => ProviderScope(
        key: const ValueKey('session-check'),
        overrides: [preferencesProvider.overrideWithValue(preferences)],
        child: const _SessionWaiting(),
      ),
      site: () => ProviderScope(
        key: ValueKey('site-mode/${auth.user!.owner}'),
        overrides: [
          preferencesProvider.overrideWithValue(preferences),
          localStoreProvider.overrideWithValue(localStore),
          diskCacheProvider.overrideWithValue(cache),
          authRepositoryProvider.overrideWithValue(auth),
          supplementSessionProvider.overrideWithValue(supplement),
          myContentRepositoryProvider.overrideWithValue(
            JavbusMyContentRepository(auth),
          ),
          siteLinksProvider.overrideWithValue(siteLinks),
          forumWriteRepositoryProvider.overrideWith(
            (ref) =>
                JavbusForumWriteRepository(auth, ref.read(localStoreProvider)),
          ),
          forumReadRepositoryProvider.overrideWith(
            (ref) =>
                JavbusForumRepository(auth.client, auth: auth, cache: cache),
          ),
          catalogProvider.overrideWith((ref) => catalog(ref, forum: true)),
        ],
        child: restoringSession && auth.loginRevision == null
            ? StartupProfileGate(
                waiting: const _SessionWaiting(),
                child: LaunchReady(
                  child: JNextApp(initialLocation: initialLocation),
                ),
              )
            : LaunchReady(child: JNextApp(initialLocation: initialLocation)),
      ),
    ),
  );
}

class _SessionWaiting extends ConsumerWidget {
  const _SessionWaiting();
  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
    scrollBehavior: appScrollBehavior,
    debugShowCheckedModeBanner: false,
    theme: AppTheme.material(AppTheme.light),
    darkTheme: AppTheme.material(AppTheme.dark),
    themeMode: ref.watch(themeProvider),
    home: const Scaffold(
      body: SafeArea(child: Center(child: LaunchMark())),
    ),
  );
}
