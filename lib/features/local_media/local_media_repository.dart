import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/local_store.dart';
import '../../shared/data/movie_code.dart';
import '../../shared/state/app_state.dart';
import '../auth/auth_repository.dart';

const videoExtensions = {
  'mp4',
  'mkv',
  'avi',
  'mov',
  'm4v',
  'wmv',
  'ts',
  'm2ts',
  'webm',
};
bool isLocalVideo(String name) =>
    videoExtensions.contains(name.split('.').last.toLowerCase()) &&
    name.contains('.');

/// Keep the post recognizer conservative; underscores in file names are separators.
Set<String> localMovieCodes(String name, String parent) {
  Set<String> codes(String text) =>
      movieCodeRanges(text.replaceAll('_', ' '))
          .map((match) => match.query)
          .toSet();
  final dot = name.lastIndexOf('.');
  final file = codes(dot < 0 ? name : name.substring(0, dot));
  final folder = codes(parent);
  if (file.isEmpty) return folder;
  return {...file, ...folder};
}

String? catalogMovieCode(CatalogItem item) {
  final explicit = item.movieCode ?? item.movieInfo?.fields['识别码'];
  final values = movieCodeRanges(explicit ?? item.subtitle)
      .map((e) => e.query)
      .toSet();
  return values.length == 1 ? values.single : null;
}

class MediaDirectory {
  const MediaDirectory(this.token, this.name);
  final String token, name;
  bool get usesShizuku => token.startsWith('shizuku:');
  Map<String, dynamic> toJson() => {'token': token, 'name': name};
  factory MediaDirectory.fromJson(Map<String, dynamic> data) =>
      MediaDirectory(data['token'] as String, data['name'] as String);
}

class LocalVideo {
  const LocalVideo({
    required this.directory,
    required this.file,
    required this.name,
    required this.parent,
    required this.bytes,
    this.modified = 0,
    this.available = true,
    this.bindings = const {},
  });
  final String directory, file, name, parent;
  final int bytes, modified;
  final bool available;
  // Website identifiers are account-scoped; never expose another owner's binding.
  final Map<String, String> bindings;
  String get id => jsonEncode([directory, file]);
  Set<String> get codes => localMovieCodes(name, parent);
  LocalVideo copy({bool? available, Map<String, String>? bindings}) =>
      LocalVideo(
        directory: directory,
        file: file,
        name: name,
        parent: parent,
        bytes: bytes,
        modified: modified,
        available: available ?? this.available,
        bindings: bindings ?? this.bindings,
      );
  Map<String, dynamic> toJson() => {
    'directory': directory,
    'file': file,
    'name': name,
    'parent': parent,
    'bytes': bytes,
    'modified': modified,
    'available': available,
    'bindings': bindings,
  };
  factory LocalVideo.fromJson(Map<String, dynamic> data) => LocalVideo(
    directory: data['directory'] as String,
    file: data['file'] as String,
    name: data['name'] as String,
    parent: data['parent'] as String,
    bytes: (data['bytes'] as num).toInt(),
    modified: (data['modified'] as num?)?.toInt() ?? 0,
    available: data['available'] as bool,
    bindings: Map<String, String>.from(data['bindings'] as Map),
  );
}

/// Observe the established session without starting login verification in guest mode.
final localMediaOwnerProvider = Provider<String?>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  if (auth == null) return null;
  void changed() => ref.invalidateSelf();
  auth.addListener(changed);
  ref.onDispose(() => auth.removeListener(changed));
  return auth.verified ? auth.user?.owner : null;
});

final localMediaPlatformProvider = Provider(
  (ref) => const LocalMediaPlatform(),
);

class LocalMediaPlatform {
  const LocalMediaPlatform();
  static const channel = MethodChannel('io.github.jnext/local-media');
  bool get supportsShizuku =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Future<({bool running, bool authorized, String storage})>
  shizukuStatus() async {
    final value = (await channel.invokeMapMethod<String, dynamic>(
      'shizukuStatus',
    ))!;
    return (
      running: value['running'] as bool,
      authorized: value['authorized'] as bool,
      storage: value['storage'] as String,
    );
  }

  Future<void> requestShizuku() => channel.invokeMethod('requestShizuku');
  Future<void> openShizuku() => channel.invokeMethod('openShizuku');
  Future<({List<({String name, String path})> folders, int? next})>
  shizukuFolders(String path, {int offset = 0}) async {
    final value = jsonDecode(
      (await channel.invokeMethod<String>('shizukuFolders', {
        'path': path,
        'offset': offset,
      }))!,
    ) as Map<String, dynamic>;
    return (
      folders: [
        for (final item in value['items'] as List)
          (name: item['name'] as String, path: item['file'] as String),
      ],
      next: value['next'] as int?,
    );
  }

  Future<MediaDirectory> authorizeShizukuDirectory(String path) async =>
      MediaDirectory.fromJson(
        (await channel.invokeMapMethod<String, dynamic>(
          'authorizeShizukuDirectory',
          path,
        ))!,
      );
  void onPlaybackPause(
    VoidCallback? callback, {
    ValueChanged<String>? onUnavailable,
  }) => channel.setMethodCallHandler(
    callback == null
        ? null
        : (call) async {
            if (call.method == 'pausePlayback') {
              callback();
              if (call.arguments case final String message) {
                onUnavailable?.call(message);
              }
            }
          },
  );
  Future<double> brightness() async =>
      (await channel.invokeMethod<num>('getBrightness'))?.toDouble() ?? .5;
  Future<void> setBrightness(double value) =>
      channel.invokeMethod('setBrightness', value);
  Future<void> resetBrightness() => channel.invokeMethod('resetBrightness');
  Future<bool> requestPlaybackFocus() async =>
      await channel.invokeMethod<bool>('requestPlaybackFocus') ?? false;
  Future<void> releasePlaybackFocus() =>
      channel.invokeMethod('releasePlaybackFocus');
  Future<MediaDirectory?> pickDirectory() async {
    final data = await channel.invokeMapMethod<String, dynamic>(
      'pickDirectory',
    );
    return data == null ? null : MediaDirectory.fromJson(data);
  }

  Future<List<LocalVideo>> scan(MediaDirectory directory) async {
    final files = await channel.invokeListMethod<Map>(
      'scanDirectory',
      directory.token,
    );
    if (files == null) throw StateError('扫描未完成');
    return files
        .map(
          (data) => LocalVideo(
            directory: directory.token,
            file: data['file'] as String,
            name: data['name'] as String,
            parent: (data['parent'] as String).isEmpty
                ? directory.name
                : data['parent'] as String,
            bytes: (data['bytes'] as num).toInt(),
            modified: (data['modified'] as num?)?.toInt() ?? 0,
          ),
        )
        .where((file) => isLocalVideo(file.name))
        .toList();
  }

  Future<({String uri, String lease})> open(LocalVideo video) async {
    final data = await channel.invokeMapMethod<String, dynamic>('openFile', {
      'directory': video.directory,
      'file': video.file,
    });
    if (data == null) throw StateError('无法读取文件');
    return (uri: data['uri'] as String, lease: data['lease'] as String);
  }

  Future<({String uri, String lease})?> pickSubtitle() async {
    final data = await channel.invokeMapMethod<String, dynamic>('pickSubtitle');
    return data == null
        ? null
        : (uri: data['uri'] as String, lease: data['lease'] as String);
  }

  Future<void> close(String lease) => channel.invokeMethod('closeFile', lease);
  Future<Uint8List?> thumbnail(LocalVideo video) => channel.invokeMethod(
    'thumbnail',
    {'directory': video.directory, 'file': video.file},
  );
  Future<void> forget(MediaDirectory directory) =>
      channel.invokeMethod('forgetDirectory', directory.token);
}

/// Derived previews share the existing bounded cache and can be regenerated.
final localVideoThumbnailProvider = FutureProvider.autoDispose
    .family<Uint8List?, LocalVideo>((ref, video) async {
      if (!video.available) return null;
      final cache = ref.watch(diskCacheProvider);
      final generation = cache?.generation;
      final key =
          'local-media-thumbnail/v1/${jsonEncode([video.id, video.bytes, video.modified])}';
      final saved = await cache?.read(key);
      if (saved != null) return saved;
      try {
        final bytes = await ref
            .read(localMediaPlatformProvider)
            .thumbnail(video);
        if (bytes != null && bytes.isNotEmpty) {
          await cache?.write(key, bytes, generation: generation);
          return bytes;
        }
      } catch (_) {
        // Unsupported codecs or revoked access must not hide the playable file.
      }
      return null;
    }, retry: (_, _) => null);

final localMediaProvider = Provider<LocalMediaRepository>((ref) {
  final value = LocalMediaRepository(
    ref.watch(localStoreProvider),
    ref.watch(localMediaPlatformProvider),
  );
  ref.onDispose(value.dispose);
  return value;
});

class LocalMediaRepository extends ChangeNotifier {
  LocalMediaRepository(this.store, this.platform);
  final LocalStore store;
  final LocalMediaPlatform platform;
  List<MediaDirectory> directories = const [];
  List<LocalVideo> videos = const [];
  bool loaded = false, _disposed = false;
  Future<void>? _loading;
  Future<void> _pending = Future.value();
  static const _key = 'local-media/index-v1';
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() => _loading ??= _load().catchError((Object e) {
    _loading = null;
    throw e;
  });
  Future<void> _load() async {
    final data = (await store.records(_key))[_key];
    if (data != null) {
      final map = jsonDecode(data) as Map<String, dynamic>;
      directories = (map['directories'] as List)
          .map((e) => MediaDirectory.fromJson(e))
          .toList();
      videos = (map['videos'] as List)
          .map((e) => LocalVideo.fromJson(e))
          .toList();
    }
    loaded = true;
    _changed();
  }

  Future<void> _write(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> _save(List<MediaDirectory> roots, List<LocalVideo> files) async {
    await store.writeRecord(
      _key,
      jsonEncode({
        'directories': roots.map((e) => e.toJson()).toList(),
        'videos': files.map((e) => e.toJson()).toList(),
      }),
    );
    directories = List.unmodifiable(roots);
    videos = List.unmodifiable(files);
    _changed();
  }

  Future<void> add(MediaDirectory directory) => _write(() async {
    await load();
    if (directories.any((d) => d.token == directory.token)) return;
    await _save([...directories, directory], videos);
  });
  Future<void> scan(MediaDirectory directory) async {
    await load();
    // Complete enumeration first: an interrupted scan must not mark files missing.
    final found = await platform.scan(directory);
    await _write(() async {
      if (!directories.any((d) => d.token == directory.token)) return;
      final old = {
        for (final file in videos.where((v) => v.directory == directory.token))
          file.file: file,
      };
      final current = <LocalVideo>[
        for (final file in found)
          file.copy(bindings: old.remove(file.file)?.bindings),
        for (final file in old.values) file.copy(available: false),
      ];
      await _save(directories, [
        ...videos.where((v) => v.directory != directory.token),
        ...current,
      ]);
    });
  }

  Future<void> remove(MediaDirectory directory) => _write(() async {
    await load();
    await _save(
      directories.where((d) => d.token != directory.token).toList(),
      videos.where((v) => v.directory != directory.token).toList(),
    );
    // Forget only the permission; never delete the user's files.
    await platform.forget(directory);
  });
  Future<void> bind(
    String id,
    String owner,
    String? movie, {
    bool Function()? isCurrent,
  }) => _write(() async {
    await load();
    if (isCurrent != null && !isCurrent()) return;
    if (!owner.startsWith('javbus:user:') ||
        (movie != null && !movie.startsWith('javbus:movie:'))) {
      throw ArgumentError('无效的影片关联');
    }
    await _save(directories, [
      for (final video in videos)
        if (video.id != id)
          video
        else
          video.copy(
            bindings: {
              ...({...video.bindings}..remove(owner)),
              owner: ?movie,
            },
          ),
    ]);
  });
  List<LocalVideo> forMovie(String owner, String movie) =>
      videos.where((v) => v.bindings[owner] == movie).toList();
  Future<Duration> position(LocalVideo video) async {
    final value = (await store.records(
      'local-media/progress/',
    ))['local-media/progress/${video.id}'];
    return Duration(milliseconds: int.tryParse(value ?? '') ?? 0);
  }

  Future<void> savePosition(LocalVideo video, Duration position) => _write(
    () => store.writeRecord(
      'local-media/progress/${video.id}',
      '${position.inMilliseconds}',
    ),
  );
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
