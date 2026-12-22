import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/data/local_store.dart';
import '../forum/saved_images_repository.dart';
import 'backup_data.dart';
import 'backup_platform.dart';
import 'backup_repository.dart';

@pragma('vm:entry-point')
Future<void> backupBackgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  const platform = BackupPlatform();
  final store = SqliteLocalStore();
  final preferences = await SharedPreferences.getInstance();
  await preferences.reload();
  final images = SavedImagesRepository(
    store,
    () async => Directory((await platform.workspace())['imagesPath'] as String),
  );
  final repository = BackupRepository(
    BackupData(store, preferences, platform, images),
    platform,
  );
  BackupPlatform.channel.setMethodCallHandler((call) async {
    if (call.method == 'cancelBackup') await repository.cancel();
  });
  try {
    final id = await BackupPlatform.channel.invokeMethod<String>(
      'backgroundRequest',
    );
    await repository.load();
    final plan = repository.plans
        .where((p) => p.id == id && p.automatic)
        .firstOrNull;
    if (plan != null &&
        (plan.scheduledAt == null ||
            !(DateTime.tryParse(plan.scheduledAt!) ?? DateTime.now()).isAfter(
              DateTime.now(),
            ))) {
      await repository.export(plan);
    }
  } catch (_) {
    // Export persists the actual failure; never fake completion or retry POSTs.
  } finally {
    try {
      await repository.load();
      await platform.schedule(repository.plans);
    } catch (_) {
      /* Preserve the last stored failure for foreground inspection. */
    }
    repository.dispose();
    await BackupPlatform.channel.invokeMethod<void>('backgroundComplete');
  }
}
