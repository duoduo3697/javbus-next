import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'magnet_link.dart';
import 'download_link.dart';

final platformActionsProvider = Provider<PlatformActions>(
  (ref) => const PlatformActions(),
);

class PlatformActions {
  const PlatformActions();
  static const _channel = MethodChannel('io.github.jnext/actions');
  Future<bool> hasColorEmojiFont() async {
    try {
      return await _channel.invokeMethod<bool>('hasColorEmojiFont') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> finishLaunch() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('launchReady');
    } on MissingPluginException {
      // Flutter keeps the same final mark while running on an older host.
    } on PlatformException catch (error) {
      debugPrint('Launch handoff failed: ${error.code}');
    }
  }

  Future<void> syncTheme(String mode) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('syncTheme', mode);
    } on MissingPluginException {
      // Older hosts and widget tests still retain the Flutter theme preference.
    } on PlatformException catch (error) {
      debugPrint('Launch theme synchronization failed: ${error.code}');
    }
  }

  Future<String> zipDirectory() async =>
      (await _channel.invokeMethod<String>('zipDirectory'))!;
  Future<Map<String, String>?> pickZip() =>
      _channel.invokeMapMethod<String, String>('pickZip');
  Future<String?> pickZipFolder() =>
      _channel.invokeMethod<String>('pickZipFolder');
  Future<String?> exportZip(String path, String folder, String name) =>
      _channel.invokeMethod<String>('exportZip', {
        'path': path,
        'folder': folder,
        'name': name,
      });

  Future<Uint8List?> pickImage() async =>
      _channel.invokeMethod<Uint8List>('pickImage');
  Future<Map<String, Uint8List>> avatarVariants(Uint8List bytes) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'avatarVariants',
      bytes,
    );
    if (result == null) throw StateError('Avatar conversion unavailable');
    return result.map((key, value) => MapEntry(key, value as Uint8List));
  }

  Future<String> updateDirectory() async =>
      (await _channel.invokeMethod<String>('updateDirectory'))!;
  Future<String> cacheDirectory() async =>
      (await _channel.invokeMethod<String>('cacheDirectory'))!;
  Future<void> verifyApk(
    String path, {
    String? sha256,
    bool requireNewer = true,
  }) async {
    await _channel.invokeMethod<void>('verifyApk', {
      'path': path,
      'sha256': sha256,
      'requireNewer': requireNewer,
    });
  }

  Future<bool> installApk(String path) async =>
      await _channel.invokeMethod<bool>('installApk', path) ?? false;

  Future<int> cacheBytes() async =>
      await _channel.invokeMethod<int>('cacheBytes') ?? 0;
  Future<void> clearCache() async {
    await _channel.invokeMethod<void>('clearCache');
  }

  Future<Map<String, String>> systemInfo() async {
    final info = await _channel.invokeMapMethod<String, String>('systemInfo');
    if (info == null) throw StateError('System information unavailable');
    return info;
  }

  Future<String> imageDirectory() async =>
      (await _channel.invokeMethod<String>('imageDirectory'))!;

  Future<void> saveImage(Uint8List bytes) async {
    await _channel.invokeMethod<void>('saveImage', bytes);
  }

  Future<void> openExternal(Uri uri) async {
    if (!{'https', 'http'}.contains(uri.scheme) || uri.host.isEmpty) {
      throw ArgumentError('Invalid web URL');
    }
    await _channel.invokeMethod<void>('openExternal', uri.toString());
  }

  Future<void> openMagnet(String link) async {
    if (!isMagnetLink(link)) throw ArgumentError('Invalid magnet link');
    await _channel.invokeMethod<void>('openMagnet', link);
  }

  Future<void> openDownloadLink(String link) async {
    if (!isDownloadLink(link)) throw ArgumentError('Invalid download link');
    await _channel.invokeMethod<void>('openDownloadLink', link);
  }
}
