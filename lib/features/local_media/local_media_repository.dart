import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/catalog.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/local_store.dart';
import '../../shared/data/movie_code.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/image_retention.dart';
import '../auth/auth_repository.dart';
import '../javdb/supplement_state.dart';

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
const _imageExtensions = {
  'jpg',
  'jpeg',
  'png',
  'webp',
  'gif',
  'bmp',
  'heic',
  'heif',
};
String _extension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

bool isLocalImage(String name) => _imageExtensions.contains(_extension(name));
bool isLocalVideo(String name) => videoExtensions.contains(_extension(name));

/// Keep the post recognizer conservative; underscores in file names are separators.
Set<String> localMovieCodes(String name, String parent) {
  Set<String> codes(String text) {
    final clean = text.replaceAll('_', ' ');
    return {
      ...movieCodeRanges(clean).map((match) => match.query),
      for (final match in RegExp(
        r'(?<![A-Za-z0-9])[A-Z]{2,6}[-－–— ][A-Z][0-9]{2,5}(?![A-Za-z0-9])',
        caseSensitive: false,
      ).allMatches(clean))
        if (!const {
          'AVC',
          'HEVC',
          'AAC',
          'DTS',
          'XVID',
          'WEB',
          'SHA',
          'UTF',
          'ISO',
          'HTTP',
          'HTTPS',
          'API',
        }.contains(RegExp(r'^[A-Za-z]+').stringMatch(match[0]!)!.toUpperCase()))
          match[0]!.toUpperCase().replaceAll(RegExp(r'[-－–— ]'), '-'),
    };
  }

  final dot = name.lastIndexOf('.');
  final file = codes(dot < 0 ? name : name.substring(0, dot));
  final folder = codes(parent);
  if (file.isEmpty) return folder;
  return {...file, ...folder};
}

String? catalogMovieCode(CatalogItem item) {
  final explicit = item.movieCode ?? item.movieInfo?.fields['识别码'];
  final values = localMovieCodes(explicit ?? item.subtitle, '');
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
  bool get isImage => isLocalImage(name);
  Set<String> get codes => isImage ? const {} : localMovieCodes(name, parent);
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
  void changed() => ref.invalidateSelf();
  auth?.addListener(changed);
  ref.onDispose(() => auth?.removeListener(changed));
  final supplement = ref.watch(supplementSessionProvider);
  ref.watch(supplementStatusProvider);
  return auth?.verified == true
      ? auth!.user?.owner
      : supplement?.available == true
      ? supplement?.owner
      : null;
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
  bool get supportsSystemVolume =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Future<double> volume() async =>
      (await channel.invokeMethod<num>('getSystemVolume'))!.toDouble();
  Future<double> setVolume(double value) async =>
      (await channel.invokeMethod<num>('setSystemVolume', value))!.toDouble();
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
        .where((file) => isLocalVideo(file.name) || file.isImage)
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
    video.isImage ? 'imageThumbnail' : 'thumbnail',
    {'directory': video.directory, 'file': video.file},
  );
  Future<Uint8List?> picture(LocalVideo image) => channel.invokeMethod(
    'imagePreview',
    {'directory': image.directory, 'file': image.file},
  );
  Future<void> forget(MediaDirectory directory) =>
      channel.invokeMethod('forgetDirectory', directory.token);
}

// Android and iOS each process local files on a serial worker. Keep just
// one thumbnail ahead of that worker so scrolling and opening a large image
// cannot leave hundreds of obsolete native calls ahead of the current page.
final _thumbnailQueueProvider = Provider((ref) => _ThumbnailQueue());

class _ThumbnailQueue {
  int _active = 0;
  final _waiting = <Completer<bool>>{};

  Future<Uint8List?> read(Ref ref, LocalVideo file) async {
    if (_active == 2) {
      final ready = Completer<bool>();
      _waiting.add(ready);
      ref.onDispose(() {
        if (_waiting.remove(ready)) ready.complete(false);
      });
      if (!await ready.future) return null;
    } else {
      _active++;
    }
    try {
      if (!ref.mounted) return null;
      return await ref.read(localMediaPlatformProvider).thumbnail(file);
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        final next = _waiting.first;
        _waiting.remove(next);
        next.complete(true);
      }
    }
  }
}

/// Derived previews share the existing bounded cache and can be regenerated.
final localVideoThumbnailProvider = FutureProvider.autoDispose
    .family<Uint8List?, LocalVideo>((ref, video) async {
      if (!video.available) return null;
      final cache = ref.watch(diskCacheProvider);
      final retained = ref.watch(imageRetentionProvider);
      void retain(Uint8List bytes) {
        if (!ref.mounted) return;
        final link = ref.keepAlive();
        final key = ('local-thumbnail', video);
        retained.retain(key, bytes.lengthInBytes, link.close);
        ref.onResume(() => retained.touch(key));
        ref.onCancel(() {
          if (!retained.touch(key)) {
            scheduleMicrotask(() {
              if (ref.mounted) {
                retained.retain(
                  key,
                  bytes.lengthInBytes,
                  ref.keepAlive().close,
                );
              }
            });
          }
        });
        ref.onDispose(() => retained.forget(key));
      }

      final generation = cache?.generation;
      final key =
          'local-media-thumbnail/v1/${jsonEncode([video.id, video.bytes, video.modified])}';
      final saved = await cache?.read(key);
      if (!ref.mounted) return null;
      if (saved != null) {
        retain(saved);
        return saved;
      }
      try {
        final bytes = await ref.read(_thumbnailQueueProvider).read(ref, video);
        if (bytes != null && bytes.isNotEmpty) {
          await cache?.write(key, bytes, generation: generation);
          retain(bytes);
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

class LocalResume {
  const LocalResume(this.fileId, this.position, this.duration);
  final String fileId;
  final Duration position, duration;
  Map<String, dynamic> toJson() => {
    'file': fileId,
    'position': position.inMilliseconds,
    'duration': duration.inMilliseconds,
  };
  static LocalResume? decode(String? raw) {
    try {
      final value = jsonDecode(raw!) as Map<String, dynamic>;
      final file = value['file'] as String;
      final position = (value['position'] as num).toInt();
      final duration = (value['duration'] as num).toInt();
      if (file.isEmpty || position <= 0 || duration < 0) return null;
      return LocalResume(
        file,
        Duration(milliseconds: position),
        Duration(milliseconds: duration),
      );
    } on Object {
      return null;
    }
  }
}

class LocalMediaIssue {
  const LocalMediaIssue(
    this.message, {
    this.reauthorize = false,
    this.shizuku = false,
  });
  final String message;
  final bool reauthorize, shizuku;
  factory LocalMediaIssue.from(Object error, MediaDirectory directory) {
    final code = error is PlatformException ? error.code : '';
    return LocalMediaIssue(
      switch (code) {
        'media_permission' => '目录授权已失效，原有记录已保留',
        'media_missing' => '文件或目录暂时无法读取，请核对位置与授权',
        'shizuku_stopped' => 'Shizuku 服务未运行，原有记录已保留',
        'shizuku_denied' => 'Shizuku 尚未授权，原有记录已保留',
        _ =>
          error is PlatformException
              ? error.message ?? '目录读取未完成，原有记录已保留'
              : '目录读取未完成，原有记录已保留',
      },
      reauthorize:
          !directory.usesShizuku &&
          const {
            'media_permission',
            'media_access_failed',
            'revoked',
          }.contains(code),
      shizuku: directory.usesShizuku,
    );
  }
}

class LocalFilmGroup {
  const LocalFilmGroup(this.id, this.name, this.files);
  final String id, name;
  final Set<String> files;
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'files': files.toList(),
  };
}

// Keep other directories in order, then append the new listing and finally
// the records that were missing from this completed scan.
class _DirectoryMerge {
  _DirectoryMerge(List<LocalVideo> existing, String token) {
    for (final file in existing) {
      if (file.directory == token) {
        _missing[file.file] = file;
      } else {
        _files.add(file);
      }
    }
  }

  final _files = <LocalVideo>[];
  final _missing = <String, LocalVideo>{};

  void add(LocalVideo file) {
    final previous = _missing.remove(file.file);
    _files.add(file.copy(bindings: previous?.bindings));
  }

  List<LocalVideo> finish() {
    for (final file in _missing.values) {
      _files.add(file.copy(available: false));
    }
    return _files;
  }
}

class LocalMediaRepository extends ChangeNotifier {
  LocalMediaRepository(this.store, this.platform);
  final LocalStore store;
  final LocalMediaPlatform platform;
  List<MediaDirectory> directories = const [];
  List<LocalVideo> videos = const [], images = const [];
  Map<String, Map<String, CatalogItem>> matches = const {};
  Map<String, List<LocalFilmGroup>> filmGroups = const {};
  Map<String, List<LocalFilmGroup>> imageGroups = const {};
  List<LocalFilmGroup> groupsFor(String? owner, {bool pictures = false}) =>
      (pictures ? imageGroups : filmGroups)[owner ?? 'device'] ?? const [];
  bool loaded = false, _disposed = false;
  Future<void>? _loading;
  Future<void> _pending = Future.value();
  static const _key = 'local-media/index-v1';
  static const _recentKey = 'local-media/recent-v1';
  final recent = ValueNotifier<LocalResume?>(null);
  final issues = <String, LocalMediaIssue>{};
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() => _loading ??= _load().catchError((Object e) {
    _loading = null;
    throw e;
  });
  Future<void> _load() async {
    final data = await store.readRecord(_key);
    if (data != null) {
      final map = jsonDecode(data) as Map<String, dynamic>;
      directories = (map['directories'] as List)
          .map((e) => MediaDirectory.fromJson(e))
          .toList();
      videos = List.unmodifiable(
        (map['videos'] as List).map((e) => LocalVideo.fromJson(e)),
      );
      images = List.unmodifiable(
        (map['images'] as List? ?? const [])
            .map((row) => LocalVideo.fromJson(row))
            .where((f) => f.isImage),
      );
      final restored = <String, Map<String, CatalogItem>>{};
      for (final owner
          in (map['matches'] is Map ? map['matches'] as Map : const {})
              .entries) {
        if (owner.key is! String ||
            !_validOwner(owner.key) ||
            owner.value is! Map) {
          continue;
        }
        final items = <String, CatalogItem>{};
        for (final entry in (owner.value as Map).entries) {
          try {
            final item = CacheSnapshots.decodeItem(entry.value);
            if (item.id == entry.key &&
                item.kind == ContentKind.movie &&
                _validBinding(owner.key, item.id)) {
              items[item.id] = _summary(item);
            }
          } on Object {
            // A bad optional summary must not discard files or bindings.
          }
        }
        restored[owner.key] = Map.unmodifiable(items);
      }
      matches = Map.unmodifiable(restored);
      Map<String, List<LocalFilmGroup>> readGroups(
        String key,
        List<LocalVideo> media,
      ) {
        final groups = <String, List<LocalFilmGroup>>{};
        if (map[key] case final Map saved) {
          for (final entry in saved.entries) {
            if (entry.key is! String ||
                (entry.key != 'device' && !_validOwner(entry.key)) ||
                entry.value is! List) {
              continue;
            }
            final decoded = <LocalFilmGroup>[];
            for (final value in entry.value as List) {
              if (value case {
                'id': final String id,
                'name': final String name,
                'files': final List files,
              }) {
                if (id.isNotEmpty &&
                    name.trim().isNotEmpty &&
                    !decoded.any((g) => g.id == id)) {
                  decoded.add(
                    LocalFilmGroup(
                      id,
                      name.trim(),
                      files.whereType<String>().toSet(),
                    ),
                  );
                }
              }
            }
            groups[entry.key] = decoded;
          }
        }
        return _normalizeGroups(groups, media);
      }

      filmGroups = readGroups('filmGroups', videos);
      imageGroups = readGroups('imageGroups', images);
    }
    recent.value = LocalResume.decode(await store.readRecord(_recentKey));
    loaded = true;
    _changed();
  }

  Future<void> _write(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> _save(
    List<MediaDirectory> roots,
    List<LocalVideo> files, {
    Map<String, Map<String, CatalogItem>>? profiles,
    Map<String, List<LocalFilmGroup>>? groups,
    List<LocalVideo>? newImages,
    bool pictures = false,
  }) async {
    final normalized = _normalizeGroups(
      !pictures && groups != null ? groups : filmGroups,
      files,
    );
    final photos = newImages ?? images;
    final albums = newImages == null && !pictures
        ? imageGroups
        : _normalizeGroups(
            pictures && groups != null ? groups : imageGroups,
            photos,
          );
    final used = <String, Set<String>>{};
    for (final file in files) {
      for (final entry in file.bindings.entries) {
        used.putIfAbsent(entry.key, () => <String>{}).add(entry.value);
      }
    }
    final kept = {
      for (final owner in (profiles ?? matches).entries)
        if (used.containsKey(owner.key))
          owner.key: Map<String, CatalogItem>.unmodifiable({
            for (final entry in owner.value.entries)
              if (used[owner.key]!.contains(entry.key)) entry.key: entry.value,
          }),
    };
    await store.writeRecord(
      _key,
      jsonEncode({
        'directories': roots.map((e) => e.toJson()).toList(),
        'images': photos.map((e) => e.toJson()).toList(),
        'imageGroups': {
          for (final entry in albums.entries)
            entry.key: entry.value.map((g) => g.toJson()).toList(),
        },
        'videos': files.map((e) => e.toJson()).toList(),
        'matches': {
          for (final owner in kept.entries)
            owner.key: {
              for (final entry in owner.value.entries)
                entry.key: CacheSnapshots.item(entry.value),
            },
        },
        'filmGroups': {
          for (final entry in normalized.entries)
            entry.key: entry.value.map((g) => g.toJson()).toList(),
        },
      }),
    );
    directories = List.unmodifiable(roots);
    if (!identical(files, videos)) videos = List.unmodifiable(files);
    if (newImages != null) images = List.unmodifiable(newImages);
    imageGroups = albums;
    matches = Map.unmodifiable(kept);
    filmGroups = normalized;
    _changed();
  }

  // A matched film can have several files. Keep the entire film in one group,
  // including when separately grouped files are later matched to the same film.
  static Map<String, List<LocalFilmGroup>> _normalizeGroups(
    Map<String, List<LocalFilmGroup>> groups,
    List<LocalVideo> videos,
  ) {
    if (groups.isEmpty) return const {};
    final byFile = {for (final video in videos) video.id: video};
    final result = <String, List<LocalFilmGroup>>{};
    for (final entry in groups.entries) {
      final filmOwners = <String, String>{};
      final fileOwners = <String, String>{};
      for (final group in entry.value) {
        for (final id in group.files) {
          final video = byFile[id];
          if (video == null) continue;
          fileOwners.putIfAbsent(id, () => group.id);
          final binding = video.bindings[entry.key];
          if (binding != null) filmOwners.putIfAbsent(binding, () => group.id);
        }
      }
      final members = <String, Set<String>>{};
      for (final video in videos) {
        final binding = video.bindings[entry.key];
        final group = binding == null
            ? fileOwners[video.id]
            : filmOwners[binding];
        if (group != null) {
          members.putIfAbsent(group, () => <String>{}).add(video.id);
        }
      }
      result[entry.key] = List.unmodifiable([
        for (final group in entry.value)
          if (members[group.id]?.isNotEmpty == true)
            LocalFilmGroup(
              group.id,
              group.name,
              Set.unmodifiable(members[group.id]!),
            ),
      ]);
    }
    return Map.unmodifiable(result);
  }

  Future<void> saveFilmGroup(
    String? owner,
    String name,
    Set<String> files, {
    String? id,
    bool pictures = false,
  }) => _write(() async {
    await load();
    final key = owner ?? 'device';
    if (owner != null && !_validOwner(owner)) throw ArgumentError('无效的账号');
    final title = name.trim();
    if (title.isEmpty || title.runes.length > 40) {
      throw ArgumentError('组名需为 1–40 个字');
    }
    final existing = groupsFor(owner, pictures: pictures);
    if (id != null && !existing.any((g) => g.id == id)) {
      throw StateError('影片组已不存在');
    }
    final valid = (pictures ? images : videos).map((v) => v.id).toSet();
    if (files.isEmpty || !valid.containsAll(files)) {
      throw StateError('影片记录已变化，请重新选择');
    }
    final taken = {
      for (final g in existing)
        if (g.id != id) ...g.files,
    };
    if (files.any(taken.contains)) throw StateError('影片已属于其他组，请先移出');
    final group = LocalFilmGroup(
      id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      title,
      Set.unmodifiable(files),
    );
    await _save(
      directories,
      videos,
      pictures: pictures,
      groups: {
        ...(pictures ? imageGroups : filmGroups),
        key: [
          for (final old in existing)
            if (old.id == id) group else old,
          if (id == null) group,
        ],
      },
    );
  });

  Future<void> dissolveFilmGroup(
    String? owner,
    String id, {
    bool pictures = false,
  }) => _write(() async {
    await load();
    await _save(
      directories,
      videos,
      pictures: pictures,
      groups: {
        ...(pictures ? imageGroups : filmGroups),
        owner ?? 'device': groupsFor(
          owner,
          pictures: pictures,
        ).where((g) => g.id != id).toList(),
      },
    );
  });

  Future<void> add(MediaDirectory directory) => _write(() async {
    await load();
    if (directories.any((d) => d.token == directory.token)) return;
    await _save([...directories, directory], videos);
  });
  Future<void> scan(MediaDirectory directory) async {
    await load();
    // Complete enumeration first: an interrupted scan must not mark files missing.
    final List<LocalVideo> found;
    try {
      found = await platform.scan(directory);
    } catch (e) {
      issues[directory.token] = LocalMediaIssue.from(e, directory);
      _changed();
      rethrow;
    }
    await _write(() async {
      if (!directories.any((d) => d.token == directory.token)) return;
      final films = _DirectoryMerge(videos, directory.token);
      final photos = _DirectoryMerge(images, directory.token);
      for (final file in found) {
        (file.isImage ? photos : films).add(file);
      }
      await _save(directories, films.finish(), newImages: photos.finish());
      issues.remove(directory.token);
      _changed();
    });
  }

  Future<void> remove(MediaDirectory directory) => _write(() async {
    await load();
    await _save(
      directories.where((d) => d.token != directory.token).toList(),
      videos.where((v) => v.directory != directory.token).toList(),
      newImages: images.where((v) => v.directory != directory.token).toList(),
    );
    // Forget only the permission; never delete the user's files.
    issues.remove(directory.token);
    await platform.forget(directory);
  });
  Future<void> removeMissing(Set<String> ids) => _write(() async {
    await load();
    await _save(
      directories,
      [
        for (final video in videos)
          if (!ids.contains(video.id) || video.available) video,
      ],
      newImages: images
          .where((f) => f.available || !ids.contains(f.id))
          .toList(),
    );
  });

  /// Only apply results for the exact file objects scanned. A rescan, manual
  /// correction or removal replaces them while the network request is pending.
  Future<void> applyMatches(
    String owner,
    Map<LocalVideo, CatalogItem> pending, {
    required bool Function() isCurrent,
  }) => _write(() async {
    await load();
    if (!isCurrent() || _disposed) return;
    if (!_validOwner(owner)) throw ArgumentError('无效的账号');
    final files = videos.toList();
    final summaries = <String, CatalogItem>{};
    for (final (index, video) in videos.indexed) {
      final item = pending[video];
      if (item == null) continue;
      if (item.kind != ContentKind.movie || !_validBinding(owner, item.id)) {
        throw ArgumentError('无效的影片关联');
      }
      summaries.putIfAbsent(item.id, () => _summary(item));
      files[index] = video.copy(bindings: {...video.bindings, owner: item.id});
    }
    if (summaries.isEmpty) return;
    await _save(
      directories,
      files,
      profiles: {
        ...matches,
        owner: {...?matches[owner], ...summaries},
      },
    );
  });

  Future<void> bind(
    String id,
    String owner,
    String? movie, {
    bool Function()? isCurrent,
    CatalogItem? summary,
  }) => _write(() async {
    await load();
    if (isCurrent != null && !isCurrent()) return;
    if (!_validOwner(owner) ||
        (movie != null && !_validBinding(owner, movie)) ||
        (summary != null &&
            (summary.id != movie || summary.kind != ContentKind.movie))) {
      throw ArgumentError('无效的影片关联');
    }
    final profiles = {...matches};
    if (summary != null) {
      profiles[owner] = {...?profiles[owner], summary.id: _summary(summary)};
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
    ], profiles: profiles);
  });
  static bool _validOwner(String owner) =>
      RegExp(r'^(?:javbus|javdb):user:[A-Za-z0-9_-]+$').hasMatch(owner);
  static bool _validBinding(String owner, String id) => RegExp(
    owner.startsWith('javdb:')
        ? r'^javdb:movie:[A-Za-z0-9_-]+$'
        : r'^(?:javbus|javdb):movie:[A-Za-z0-9_-]+$',
  ).hasMatch(id);
  static CatalogItem _summary(CatalogItem item) => CatalogItem(
    id: item.id,
    kind: ContentKind.movie,
    title: item.title,
    subtitle: item.subtitle,
    body: '',
    pageUrl: item.pageUrl,
    coverUrl: item.coverUrl,
    movieCode: catalogMovieCode(item) ?? item.movieCode,
    movieSource: localMovieSource(item),
    releaseDate: item.releaseDate,
    resourceTags: item.resourceTags,
  );
  Future<Duration> position(LocalVideo video) async {
    final value = await store.readRecord('local-media/progress/${video.id}');
    return Duration(milliseconds: int.tryParse(value ?? '') ?? 0);
  }

  Future<void> savePosition(
    LocalVideo video,
    Duration position, {
    Duration? duration,
  }) => _write(() async {
    await load();
    final safe = position < Duration.zero ? Duration.zero : position;
    await store.writeRecord(
      'local-media/progress/${video.id}',
      '${safe.inMilliseconds}',
    );
    final previous = recent.value;
    if (safe == Duration.zero && previous?.fileId != video.id) return;
    final next = safe == Duration.zero
        ? null
        : LocalResume(
            video.id,
            safe,
            duration ??
                (previous?.fileId == video.id
                    ? previous!.duration
                    : Duration.zero),
          );
    await store.writeRecord(
      _recentKey,
      next == null ? null : jsonEncode(next.toJson()),
    );
    if (!_disposed) recent.value = next;
  });
  @override
  void dispose() {
    _disposed = true;
    recent.dispose();
    super.dispose();
  }
}

/// Only station metadata proves classification; file names are not consulted.
MovieSource? localMovieSource(CatalogItem item) =>
    item.movieSource ??
    (RegExp(r'^FC2[-_ ]', caseSensitive: false).hasMatch(item.movieCode ?? '')
        ? MovieSource.fc2
        : item.isRemoteMovie
        ? MovieSource.regular
        : null);
