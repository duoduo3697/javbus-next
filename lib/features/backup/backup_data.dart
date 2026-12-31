import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/data/local_backup_store.dart';
import '../../shared/data/local_store.dart';
import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../forum/saved_images_repository.dart';
import '../guest/guest_library.dart';
import '../profile/favorite_playlists.dart';
import '../local_media/local_media_repository.dart';
import 'backup_models.dart';
import 'backup_platform.dart';

String backupScope(String owner) =>
    base64Url.encode(utf8.encode(owner)).replaceAll('=', '');
String backupIdentity(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

bool validBackupBinding(String owner, String id) =>
    RegExp(
      owner.startsWith('javdb:')
          ? r'^javdb:movie:[A-Za-z0-9_-]+$'
          : r'^(javbus|javdb):movie:[A-Za-z0-9_-]+$',
    ).hasMatch(id) &&
    RegExp(r'^(javbus|javdb):user:[A-Za-z0-9_-]+$').hasMatch(owner);

Map<String, dynamic> pendingBackupValue(
  String kind,
  String owner,
  Map<String, dynamic> value,
) {
  if (!owner.startsWith('javbus:user:')) throw const BackupFailure('待核对记录归属无效');
  switch (kind) {
    case 'post-pending':
      final title = backupString(value, 'title', max: 80),
          draft = value['draftId'];
      if (draft != null &&
          (draft is! String || !RegExp(r'^\d+$').hasMatch(draft))) {
        throw const BackupFailure('主题核对目标无效');
      }
      if (value['save'] is! bool || value['delete'] is! bool) {
        throw const BackupFailure('主题核对标记无效');
      }
      return {
        'title': title,
        'draftId': draft,
        'save': value['save'],
        'delete': value['delete'],
      };
    case 'pm-pending':
      final uid = backupString(value, 'uid', max: 40);
      if (!RegExp(r'^\d+$').hasMatch(uid)) {
        throw const BackupFailure('私信核对目标无效');
      }
      return {'uid': uid, 'body': backupString(value, 'body', max: 2000)};
    case 'forum-pending':
      if (value['owner'] != owner) throw const BackupFailure('回复核对账号不匹配');
      final target = backupMap(value['target']),
          id = backupString(backupMap(value['target']), 'postId', max: 100);
      if (!RegExp(r'^javbus:post:\d+$').hasMatch(id) ||
          !const {'reply', 'comment', 'append'}.contains(target['kind'])) {
        throw const BackupFailure('回复核对目标无效');
      }
      return {
        'owner': owner,
        'message': backupString(value, 'message'),
        'target': {
          'postId': id,
          'kind': target['kind'],
          if (target['pid'] is String) 'pid': target['pid'],
          if (target['label'] is String) 'label': target['label'],
        },
      };
    default:
      throw const BackupFailure('待核对记录类型不受支持');
  }
}

bool migratablePreference(String key) =>
    const {
      'theme',
      'movieCardSize',
      'library.movieRange',
      'library.bus.movieRange',
      'library.db.movieRange',
      'library.source',
      'localFilms.scope',
      'actors.browseMode',
      'discovery.filter',
      'site.linkDomains.v1',
      'history.search',
      'history.fc2',
      'library.bus.genres',
      'history.library',
      'history.forum',
    }.contains(key) ||
    RegExp(
      r'^(browse\.[0-4]|forum\.(2|36|56)|library\.genres\.[a-zA-Z0-9_-]+)$',
    ).hasMatch(key);

void validateBackupPreference(String key, Object? value) {
  final list = const {
    'history.search',
    'history.fc2',
    'history.library',
    'history.forum',
  }.contains(key);
  if (list
      ? !(value is List &&
            value.length <= 100000 &&
            value.every((v) => v is String))
      : value is! String) {
    throw const BackupFailure('偏好值类型与当前版本不兼容');
  }
  final allowed = switch (key) {
    'theme' => const {'light', 'dark', 'system'},
    'movieCardSize' => const {'small', 'medium', 'large'},
    'library.movieRange' ||
    'library.bus.movieRange' ||
    'library.db.movieRange' => const {'magnet', 'all'},
    _ => null,
  };
  if (allowed != null && !allowed.contains(value)) {
    throw const BackupFailure('偏好选项无效');
  }
}

Map<String, dynamic> backupSummary(Object? value) {
  final summary = backupMap(value);
  for (final key in [
    'title',
    'subtitle',
    'releaseDate',
    'movieCode',
    'movieSource',
    'page',
    'cover',
    'authorId',
    'authorAvatarUrl',
    'views',
  ]) {
    if (summary[key] != null && summary[key] is! String) {
      throw const BackupFailure('收藏摘要字段无效');
    }
  }
  if (summary['resourceTags'] != null &&
      !(summary['resourceTags'] is List &&
          (summary['resourceTags'] as List).every((v) => v is String))) {
    throw const BackupFailure('收藏摘要标签无效');
  }
  if (summary['board'] != null && summary['board'] is! int) {
    throw const BackupFailure('收藏摘要分区无效');
  }
  return summary;
}

Map<String, dynamic> backupMakerFollows(Object? value) {
  final data = backupMap(value);
  for (final e in backupMap(data['entries']).entries) {
    if (!RegExp(r'^javbus:(studio|series|label):[A-Za-z0-9_-]+$')
        .hasMatch(e.key)) {
      throw const BackupFailure('制作商关注标识无效');
    }
    final v = backupMap(e.value);
    backupString(v, 'name');
    if (v['followed'] is! bool ||
        (v['alias'] != null && v['alias'] is! String) ||
        (v['prefixes'] != null &&
            !(v['prefixes'] is List &&
                (v['prefixes'] as List).every((p) => p is String)))) {
      throw const BackupFailure('制作商关注字段无效');
    }
  }
  if (data['selected'] != null && data['selected'] is! String) {
    throw const BackupFailure('制作商选中项无效');
  }
  return data;
}

BackupRecord? makerPreferences(String owner, Object? value) {
  final source = backupMakerFollows(value);
  final entries = <String, dynamic>{};
  for (final e in backupMap(source['entries']).entries) {
    final v = backupMap(e.value);
    if ((v['alias'] ?? '') != '' || (v['prefixes'] as List? ?? []).isNotEmpty) {
      entries[e.key] = {
        'name': v['name'],
        'alias': v['alias'] ?? '',
        'prefixes': v['prefixes'] ?? [],
        'followed': false,
      };
    }
  }
  return entries.isEmpty
      ? null
      : BackupRecord(owner, 'makers', 'options', {
          'value': {'entries': entries},
        });
}

class BackupCapture {
  const BackupCapture(
    this.bundle,
    this.media,
    this.leases,
    this.bytes, [
    this.unreadable = const [],
  ]);
  final List<String> unreadable;
  final BackupBundle bundle;
  final Map<String, String> media;
  final List<String> leases;
  final int bytes;
}

/// v1 exchanges logical records; storage keys are rebuilt by the inverse
/// adapter. Only these explicit kinds can be written by an imported package.
class BackupData {
  const BackupData(this.store, this.preferences, this.platform, this.images);
  final LocalStore store;
  final SharedPreferences preferences;
  final BackupPlatform platform;
  final SavedImagesRepository images;
  LocalBackupStore get storage => store is LocalBackupStore
      ? store as LocalBackupStore
      : throw const BackupFailure('当前本地存储不支持事务备份');

  Set<String> owners(LocalBackupSnapshot snapshot) {
    final result = <String>{
      'device',
      'cinema:guest',
      'javbus:guest',
      ...snapshot.favorites.keys,
    };
    final pattern = RegExp(r'(?:javbus|javdb):user:[A-Za-z0-9_-]+');
    for (final key in [...snapshot.records.keys, ...snapshot.drafts.keys]) {
      result.addAll(pattern.allMatches(key).map((m) => m[0]!));
      if (key.startsWith('saved-images/')) {
        try {
          result.add(
            utf8.decode(
              base64Url.decode(base64Url.normalize(key.split('/')[1])),
            ),
          );
        } catch (_) {
          /* A damaged scope is not reattributed. */
        }
      }
    }
    final index = snapshot.records['local-media/index-v1'];
    if (index != null) {
      final j = backupMap(jsonDecode(index));
      for (final key in ['matches', 'filmGroups', 'imageGroups']) {
        result.addAll((j[key] as Map? ?? {}).keys.whereType<String>());
      }
      for (final raw in (j['videos'] as List? ?? [])) {
        result.addAll(
          ((raw as Map)['bindings'] as Map? ?? {}).keys.cast<String>(),
        );
      }
    }
    return result.where(validBackupOwner).toSet();
  }

  Future<BackupCapture> capture(
    BackupPlan plan, {
    required void Function() check,
    required void Function(double, String) progress,
    bool skipMissing = false,
    String? cancel,
  }) async {
    final snapshot = await storage.backupSnapshot(),
        scopes = plan.allOwners ? owners(snapshot) : plan.owners.toSet();
    final resolveImage = images.batchFileResolver();
    final unreadable = <String>[];
    final keys = plan.allOwners
        ? [
            for (final key in plan.modules)
              if (key == 'local_media')
                'media_library'
              else if (backupChoices.containsKey(key))
                key,
            if (plan.modules.contains('reading_history')) ...[
              'guest_library',
              'searches',
            ],
            if (plan.modules.contains('settings')) 'maker_options',
          ]
        : plan.modules;
    if (scopes.isEmpty || scopes.any((v) => !validBackupOwner(v))) {
      throw const BackupFailure('请选择明确的账号或访客范围');
    }
    final modules = <String, List<BackupRecord>>{
      for (final id in keys)
        if (backupModules.containsKey(id)) id: [],
    };
    if (modules.length != keys.length || modules.isEmpty) {
      throw const BackupFailure('请选择支持的备份内容');
    }
    final media = <String, String>{},
        leases = <String>[],
        omissions = <String>[];
    var size = 0;
    void add(
      String module,
      String owner,
      String id,
      String kind,
      Map<String, dynamic> data,
    ) {
      if (modules.containsKey(module) && scopes.contains(owner)) {
        modules[module]!.add(BackupRecord(owner, id, kind, data));
      }
    }

    Future<({String hash, String path})> attach(
      File file,
      String type,
      String extension,
    ) async {
      check();
      final before = await file.stat();
      if (before.type != FileSystemEntityType.file || before.size <= 0) {
        throw const BackupFailure('所选原文件不存在或不可读取');
      }
      final digest = await sha256
          .bind(
            file.openRead().map((bytes) {
              check();
              return bytes;
            }),
          )
          .first;
      final after = await file.stat();
      if (before.size != after.size || before.modified != after.modified) {
        throw const BackupFailure('原文件在备份期间发生变化');
      }
      final hash = digest.toString(), path = 'media/$type/$digest.$extension';
      if (!media.containsKey(path)) {
        media[path] = file.path;
        size += before.size;
      }
      return (hash: hash, path: path);
    }

    try {
      for (final owner in scopes) {
        check();
        if (modules.containsKey('saved_images')) {
          final prefix = 'saved-images/${backupScope(owner)}/';
          final rows = snapshot.records.entries
              .where((e) => e.key.startsWith(prefix))
              .toList();
          for (final (i, row) in rows.indexed) {
            try {
              final image = SavedPostImage.fromJson(
                backupMap(jsonDecode(row.value)),
              );
              if (row.key != '$prefix${image.file}') {
                throw const BackupFailure('图片索引无效');
              }
              final file = await resolveImage(owner, image);
              final raw = await file.open();
              try {
                if (originalImageExtension(await raw.read(64)) !=
                    image.file.split('.').last) {
                  throw const BackupFailure('图片格式不匹配');
                }
              } finally {
                await raw.close();
              }
              final attached = await attach(
                file,
                'images',
                image.file.split('.').last,
              );
              final payload = {...image.toJson()}..remove('file');
              payload['collected'] = image.collected.toUtc().toIso8601String();
              payload.addAll({
                'bytes': await file.length(),
                'fileId': attached.hash,
                'mediaPath': attached.path,
              });
              add(
                'saved_images',
                owner,
                jsonEncode([image.post.id, image.url]),
                'image',
                payload,
              );
              progress(rows.isEmpty ? 1 : (i + 1) / rows.length, '正在读取收藏原图');
            } catch (error) {
              check();
              if (!skipMissing) {
                throw const BackupFailure('部分收藏图片原文件不可读取；可取消或明确跳过后生成不完整备份');
              }
              final missing = SavedPostImage.fromJson(
                backupMap(jsonDecode(row.value)),
              );
              unreadable.add(
                BackupRecord(
                  owner,
                  jsonEncode([missing.post.id, missing.url]),
                  'image',
                  {},
                ).identity,
              );
              omissions.add('图片收藏：1 个原文件不可读取');
            }
          }
        }
        for (final entry in snapshot.records.entries) {
          if (modules.containsKey('guest_library') &&
              owner == 'cinema:guest' &&
              (entry.key.startsWith('cinema/entry/') ||
                  entry.key.startsWith('cinema/favorite/'))) {
            add(
              'guest_library',
              owner,
              entry.key.substring('cinema/'.length),
              'guest',
              {'value': jsonDecode(entry.value)},
            );
          }
          for (final prefix in [
            'favorite-playlists',
            'favorite-time',
            'favorite-order',
            'favorite-action',
          ]) {
            final start = '$prefix/$owner/';
            if (entry.key.startsWith(start)) {
              add(
                'online_favorites',
                owner,
                entry.key.substring(start.length),
                prefix,
                {'value': entry.value},
              );
            }
          }
          if (modules.containsKey('maker_options') &&
              entry.key == 'maker-follows/$owner') {
            final options = makerPreferences(owner, jsonDecode(entry.value));
            if (options != null) {
              add(
                'maker_options',
                owner,
                options.id,
                options.kind,
                options.data,
              );
            }
          }
          if (modules.containsKey('online_favorites') &&
              entry.key == 'maker-follows/$owner') {
            add('online_favorites', owner, 'makers', 'maker-follows', {
              'value': jsonDecode(entry.value),
            });
          }
          for (final (prefix, kind) in [
            ('site-post-pending', 'post-pending'),
            ('pm-pending', 'pm-pending'),
          ]) {
            if (modules.containsKey('pending_submissions') &&
                entry.key == '$prefix/$owner') {
              add('pending_submissions', owner, 'pending', kind, {
                'value': pendingBackupValue(
                  kind,
                  owner,
                  backupMap(jsonDecode(entry.value)),
                ),
              });
            }
          }
          final start = 'forum-pending/$owner:';
          if (modules.containsKey('pending_submissions') &&
              entry.key.startsWith(start)) {
            add(
              'pending_submissions',
              owner,
              entry.key.substring(start.length),
              'forum-pending',
              {
                'value': pendingBackupValue(
                  'forum-pending',
                  owner,
                  backupMap(jsonDecode(entry.value)),
                ),
              },
            );
          }
        }
        if (modules.containsKey('pending_submissions')) {
          for (final entry in snapshot.records.entries.where(
            (e) => e.key.startsWith(
              'backup/imported-pending/${backupScope(owner)}/',
            ),
          )) {
            final j = backupMap(jsonDecode(entry.value));
            if (j['owner'] != owner) throw const BackupFailure('待核对账号归属无效');
            final record = BackupRecord(
              owner,
              j['recordId'] as String,
              j['kind'] as String,
              {
                'value': pendingBackupValue(
                  j['kind'] as String,
                  owner,
                  backupMap(j['value']),
                ),
              },
            );
            if (!modules['pending_submissions']!.any(
              (r) => r.identity == record.identity,
            )) {
              modules['pending_submissions']!.add(record);
            }
          }
        }
        for (final entry in snapshot.drafts.entries.where(
          (e) => modules.containsKey('drafts') && e.key.startsWith('$owner:'),
        )) {
          add('drafts', owner, entry.key.substring(owner.length + 1), 'draft', {
            'value': ForumDraft.fromJson(backupMap(jsonDecode(entry.value)))
                .toJson(),
          });
        }
        if (modules.containsKey('online_favorites')) {
          for (final id in snapshot.favorites[owner] ?? <String>{}) {
            add('online_favorites', owner, id, 'favorite', {
              'summary': snapshot.records['catalog-summary/$id'] == null
                  ? null
                  : jsonDecode(snapshot.records['catalog-summary/$id']!),
            });
          }
        }
      }
      if (modules.containsKey('local_media') ||
          modules.containsKey('media_library')) {
        final groupKey = plan.allOwners ? 'media_library' : 'local_media';
        if (!scopes.contains('device')) {
          throw const BackupFailure('本地影片包含设备级原文件与播放进度，请选择“本机”范围');
        }
        final raw = snapshot.records['local-media/index-v1'];
        final index = raw == null
            ? <String, dynamic>{}
            : backupMap(jsonDecode(raw));
        final exported = <String, String>{};
        final candidates =
            [
                  for (final v in index['videos'] as List? ?? [])
                    LocalVideo.fromJson(backupMap(v)),
                  if (plan.allOwners)
                    for (final v in index['images'] as List? ?? [])
                      LocalVideo.fromJson(backupMap(v)),
                ]
                .where(
                  (v) =>
                      v.isImage ||
                      plan.selectedVideos.isEmpty ||
                      plan.selectedVideos.contains(v.id),
                )
                .toList();
        for (final (i, video) in candidates.indexed) {
          try {
            check();
            final embed = video.isImage
                ? plan.includePictures
                : plan.includeVideos;
            final payload = <String, dynamic>{
              'name': video.name,
              'parent': video.parent,
              'bytes': video.bytes,
              'modified': video.modified,
              'bindings': {
                for (final e in video.bindings.entries)
                  if (scopes.contains(e.key)) e.key: e.value,
              },
            };
            if (embed) {
              final open = await platform.openMedia(
                video.directory,
                video.file,
                cancel: cancel,
              );
              leases.add(open['lease'] as String);
              final file = File(open['path'] as String);
              final attached = await attach(
                file,
                video.isImage ? 'images' : 'videos',
                video.name.split('.').last.toLowerCase(),
              );
              payload.addAll({
                'bytes': await file.length(),
                'fileId': attached.hash,
                'mediaPath': attached.path,
              });
            }
            final id =
                snapshot.records['backup-media-id/${video.id}'] ??
                backupIdentity(['video', video.id]);
            exported[video.id] = id;
            add(
              groupKey,
              'device',
              id,
              video.isImage ? 'picture' : 'video',
              payload,
            );
            if (video.isImage) continue;
            final position =
                int.tryParse(
                  snapshot.records['local-media/progress/${video.id}'] ?? '',
                ) ??
                0;
            add(groupKey, 'device', id, 'progress', {'positionMs': position});
            progress((i + 1) / candidates.length, '正在读取视频原文件');
          } catch (error) {
            check();
            if (!skipMissing) {
              throw BackupFailure(
                '${error is BackupFailure ? '${error.message}；' : ''}部分本地媒体不可读取，请恢复目录授权，或明确跳过后生成不完整备份',
              );
            }
            omissions.add('本地影片：1 个原文件不可读取');
          }
        }
        final matches = index['matches'] as Map? ?? {};
        for (final owner in scopes) {
          final bindings = modules[groupKey]!
              .where((r) => r.kind == 'video')
              .map((r) => (r.data['bindings'] as Map)[owner])
              .whereType<String>()
              .toSet();
          for (final e in (matches[owner] as Map? ?? {}).entries) {
            if (bindings.contains(e.key)) {
              add(groupKey, owner, e.key as String, 'match', {
                'value': e.value,
              });
            }
          }
          for (final groupType in [
            'filmGroups',
            if (plan.allOwners) 'imageGroups',
          ]) {
            for (final rawGroup
                in ((index[groupType] as Map? ?? {})[owner] as List? ?? [])) {
              final group = backupMap(rawGroup),
                  oldFiles = (backupMap(rawGroup)['files'] as List)
                      .cast<String>();
              final files = oldFiles
                  .map((f) => exported[f])
                  .whereType<String>()
                  .toList();
              if (files.isEmpty) continue;
              add(
                groupKey,
                owner,
                group['id'] as String,
                groupType == 'filmGroups' ? 'group' : 'pictureGroup',
                {'name': group['name'], 'files': files},
              );
              if (files.length != oldFiles.length) {
                omissions.add('片单有 ${oldFiles.length - files.length} 个未导出的成员');
              }
            }
          }
        }
        final recent = snapshot.records['local-media/recent-v1'];
        if (recent != null) {
          final j = backupMap(jsonDecode(recent));
          if (exported[j['file']] case final String id) {
            add(groupKey, 'device', id, 'recent', {
              'positionMs': j['position'],
              'durationMs': j['duration'],
            });
          }
        }
      }
      if (modules.containsKey('reading_history')) {
        for (final kind in snapshot.history.entries) {
          final owner = kind.key == 'cinema-movie' ? 'cinema:guest' : 'device';
          for (final e in kind.value.entries) {
            add(
              'reading_history',
              owner,
              jsonEncode([kind.key, e.key]),
              'history',
              {
                'kind': kind.key,
                'contentId': e.key,
                'visitedAt': DateTime.fromMicrosecondsSinceEpoch(
                  e.value,
                  isUtc: true,
                ).toIso8601String(),
                'summary': snapshot.records['catalog-summary/${e.key}'] == null
                    ? null
                    : jsonDecode(snapshot.records['catalog-summary/${e.key}']!),
                if (kind.key == 'post' &&
                    snapshot.records['forum-reading/${e.key}'] != null)
                  'reading': jsonDecode(
                    snapshot.records['forum-reading/${e.key}']!,
                  ),
              },
            );
          }
        }
      }
      if (scopes.contains('device') &&
          (modules.containsKey('settings') ||
              modules.containsKey('searches'))) {
        for (final key in preferences.getKeys().where(migratablePreference)) {
          add(
            plan.allOwners && searchPreference(key) ? 'searches' : 'settings',
            'device',
            key,
            'preference',
            {'value': preferences.get(key)},
          );
        }
      }
      final now = DateTime.now().toUtc().toIso8601String();
      return BackupCapture(
        BackupBundle(
          id: backupId(),
          created: now,
          updated: now,
          modules: modules,
          omissions: omissions,
        ),
        media,
        leases,
        size,
        unreadable,
      );
    } catch (_) {
      for (final lease in leases) {
        await platform.closeMedia(lease);
      }
      rethrow;
    }
  }

  /// Rebuild storage keys from validated module kinds, never accept arbitrary
  /// keys or a SQLite image from a package. Existing records win conflicts.
  Future<
    ({
      LocalBackupSnapshot snapshot,
      Map<String, Object> preferences,
      int conflicts,
      int duplicates,
    })
  >
  prepareRestore(
    BackupBundle bundle,
    Set<String> selected,
    Map<String, String> restoredImages,
    Map<String, Map<String, dynamic>> restoredVideos, {
    bool preferBackup = false,
    bool appendMembers = false,
    Map<String, String> links = const {},
    LocalBackupSnapshot? snapshot,
  }) async {
    final current = snapshot ?? await storage.backupSnapshot();
    final records = <String, String>{},
        drafts = <String, String>{},
        favorites = <String, Set<String>>{},
        history = <String, Map<String, int>>{},
        prefs = <String, Object>{};
    final replacements = <String, ({String? before, String after})>{};
    final mediaRaw = selected.contains('local_media')
        ? current.records['local-media/index-v1']
        : null;
    final media = mediaRaw == null
        ? <String, dynamic>{
            'directories': [],
            'videos': [],
            'matches': {},
            'filmGroups': {},
          }
        : backupMap(jsonDecode(mediaRaw));
    media.putIfAbsent('matches', () => <String, dynamic>{});
    media.putIfAbsent('filmGroups', () => <String, dynamic>{});
    // Each preparation uses its own freshly decoded index, including the
    // second check immediately before committing the restored files.
    final videos = (media['videos'] as List).map(backupMap).toList();
    final videoPositions = <String, int>{};
    final videoIds = <String, String>{};
    for (var i = 0; i < videos.length; i++) {
      final id = LocalVideo.fromJson(videos[i]).id;
      videoPositions.putIfAbsent(id, () => i);
      videoIds[backupIdentity(['video', id])] = id;
    }
    if (videoPositions.isNotEmpty) {
      for (final entry in current.records.entries.where(
        (e) => e.key.startsWith('backup-media-id/'),
      )) {
        videoIds[entry.value] = entry.key.substring('backup-media-id/'.length);
      }
      videoIds.removeWhere((_, id) => !videoPositions.containsKey(id));
    }
    final directories = (media['directories'] as List).map(backupMap).toList();
    final directoryTokens = {for (final d in directories) d['token']};
    void addDirectory(String token, Object? name) {
      if (directoryTokens.add(token)) {
        directories.add({'token': token, 'name': name});
      }
    }

    final pictures = (media['images'] as List? ?? []).map(backupMap).toList();
    final pictureIds = [for (final p in pictures) LocalVideo.fromJson(p).id];
    final physicalPhotos = pictureIds.toSet();
    final byPhoto = <String, String>{
      for (final id in physicalPhotos)
        current.records['backup-media-id/$id'] ?? backupIdentity(['video', id]):
            id,
    };
    final addedPhotos = <Map<String, dynamic>>[];
    final movedPhotos = <String, String>{}, movedVideos = <String, String>{};
    final linkedMatches = <(String, String)>{};
    var mediaChanged = false, conflicts = 0, duplicates = 0;
    for (final link in links.entries) {
      if (!videoPositions.containsKey(link.value) &&
          !physicalPhotos.contains(link.value)) {
        throw const BackupFailure('关联目录已改变，请重新选择');
      }
      (physicalPhotos.contains(link.value) ? byPhoto : videoIds)[link.key] =
          link.value;
      if (current.records['backup-media-id/${link.value}'] != link.key) {
        replacements['backup-media-id/${link.value}'] = (
          before: current.records['backup-media-id/${link.value}'],
          after: link.key,
        );
      }
    }
    // Physical video records must be remapped before groups/progress.
    if (selected.contains('local_media')) {
      for (final r in bundle.modules['local_media'] ?? <BackupRecord>[]) {
        if (r.kind == 'picture') {
          final name = backupString(r.data, 'name', max: 1000);
          if (r.owner != 'device' ||
              !isLocalImage(name) ||
              !RegExp(r'^[a-f0-9]{64}$').hasMatch(r.id)) {
            throw const BackupFailure('图片索引无效');
          }
          final dest = restoredVideos[r.id];
          if (dest == null) {
            if (!byPhoto.containsKey(r.id)) {
              throw const BackupFailure('本地图片尚未关联');
            }
            continue;
          }
          final photo = LocalVideo(
            directory: dest['directory'] as String,
            file: dest['file'] as String,
            name: name,
            parent: dest['parent'] as String,
            bytes: dest['bytes'] as int,
          );
          final old = byPhoto[r.id], newId = photo.id;
          if (old != null) movedPhotos[old] = newId;
          addedPhotos.add(photo.toJson());
          byPhoto[r.id] = newId;
          records['backup-media-id/$newId'] = r.id;
          addDirectory(photo.directory, dest['directoryName']);
          mediaChanged = true;
          continue;
        }
        if (r.kind != 'video') continue;
        if (r.owner != 'device') throw const BackupFailure('影片原文件的作用域无效');
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(r.id) ||
            !isLocalVideo(backupString(r.data, 'name', max: 1000))) {
          throw const BackupFailure('影片记录标识或名称无效');
        }
        backupInt(r.data, 'bytes');
        final destination = restoredVideos[r.id];
        final bindings = backupMap(r.data['bindings']);
        for (final e in bindings.entries) {
          if (!validBackupOwner(e.key) ||
              e.value is! String ||
              !RegExp(r'^(javbus|javdb):movie:[A-Za-z0-9_-]+$')
                  .hasMatch(e.value as String) ||
              !validBackupBinding(e.key, e.value as String)) {
            throw const BackupFailure('影片匹配归属无效');
          }
          linkedMatches.add((e.key, e.value as String));
        }
        final oldId = videoIds[r.id];
        final oldIndex = videoPositions[oldId];
        final keptBindings = oldIndex == null
            ? <String, String>{}
            : Map<String, String>.from(videos[oldIndex]['bindings'] as Map);
        var bindingsChanged = false;
        for (final e in bindings.entries) {
          final previous = keptBindings[e.key];
          if (previous == e.value) continue;
          if (previous != null) {
            conflicts++;
            if (!preferBackup) continue;
          }
          keptBindings[e.key] = e.value as String;
          bindingsChanged = true;
        }
        if (oldIndex != null && destination == null) {
          if (bindingsChanged) {
            videos[oldIndex]['bindings'] = keptBindings;
            mediaChanged = true;
          }
          continue;
        }
        if (destination == null) throw const BackupFailure('影片原文件尚未恢复');
        final video = LocalVideo(
          directory: destination['directory'] as String,
          file: destination['file'] as String,
          name: backupString(r.data, 'name', max: 1000),
          parent: destination['parent'] as String,
          bytes: destination['bytes'] as int,
          bindings: keptBindings,
        );
        if (!isLocalVideo(video.name)) throw const BackupFailure('影片扩展名无效');
        final newId = video.id;
        if (oldIndex != null) {
          videos[oldIndex] = video.toJson();
          videoPositions.remove(oldId);
          videoPositions[newId] = oldIndex;
          movedVideos[oldId!] = newId;
          final oldPosition = current.records['local-media/progress/$oldId'];
          if (oldPosition != null) {
            records['local-media/progress/$newId'] = oldPosition;
          }
        } else {
          videoPositions[newId] = videos.length;
          videos.add(video.toJson());
        }
        videoIds[r.id] = newId;
        records['backup-media-id/$newId'] = r.id;
        addDirectory(video.directory, destination['directoryName']);
        mediaChanged = true;
      }
    }
    const recentKey = 'local-media/recent-v1';
    final oldRecent = current.records[recentKey];
    if (movedVideos.isNotEmpty && oldRecent != null) {
      final recent = backupMap(jsonDecode(oldRecent));
      if (movedVideos[recent['file']] case final newId?) {
        replacements[recentKey] = (
          before: oldRecent,
          after: jsonEncode({...recent, 'file': newId}),
        );
      }
    }

    // Only remap existing memberships. Incoming groups already resolve
    // through the updated backup IDs below.
    void remapGroups(String key, Map<String, String> moved) {
      if (moved.isEmpty) return;
      for (final groups in (media[key] as Map? ?? {}).values) {
        for (final group in groups as List) {
          group['files'] = [
            for (final id in group['files'] as List) moved[id] ?? id,
          ];
        }
      }
    }

    remapGroups('filmGroups', movedVideos);
    remapGroups('imageGroups', movedPhotos);

    for (final module in bundle.modules.entries.where(
      (e) => selected.contains(e.key),
    )) {
      for (final r in module.value) {
        if (!validBackupOwner(r.owner)) throw const BackupFailure('账号作用域无效');
        final d = r.data;
        switch (module.key) {
          case 'saved_images':
            if (r.kind != 'image') throw const BackupFailure('图片模块记录无效');
            final file = restoredImages[r.identity];
            if (file == null) {
              continue; // Existing logical image stays untouched.
            }
            final image = SavedPostImage.fromJson({...d, 'file': file});
            if (r.id != jsonEncode([image.post.id, image.url])) {
              throw const BackupFailure('图片稳定标识无效');
            }
            records['saved-images/${backupScope(r.owner)}/$file'] = jsonEncode(
              image.toJson(),
            );
          case 'guest_library':
            if (r.owner != 'cinema:guest' ||
                r.kind != 'guest' ||
                !RegExp(
                  r'^(entry/Q\d+|favorite/(person/Q\d+|collection/[A-Za-z0-9_-]+))$',
                ).hasMatch(r.id)) {
              throw const BackupFailure('访客记录作用域无效');
            }
            if (r.id.startsWith('entry/')) {
              GuestEntry.parse(jsonEncode(d['value']));
            }
            if (r.id.startsWith('favorite/') && d['value'] != true) {
              throw const BackupFailure('访客收藏格式无效');
            }
            records['cinema/${r.id}'] = jsonEncode(d['value']);
          case 'drafts':
            if (r.kind != 'draft' ||
                !(r.owner.startsWith('javbus:user:') ||
                    const {'javbus:guest', 'guest'}.contains(r.owner))) {
              throw const BackupFailure('草稿归属无效');
            }
            drafts['${r.owner}:${r.id}'] = jsonEncode(
              ForumDraft.fromJson(backupMap(d['value'])).toJson(),
            );
          case 'pending_submissions':
            final value = pendingBackupValue(
              r.kind,
              r.owner,
              backupMap(d['value']),
            );
            records['backup/imported-pending/${backupScope(r.owner)}/${backupIdentity([r.kind, r.id])}'] =
                jsonEncode({
                  'owner': r.owner,
                  'recordId': r.id,
                  'kind': r.kind,
                  'value': value,
                });
          case 'reading_history':
            if (r.kind != 'history') throw const BackupFailure('历史记录类型无效');
            final kind = backupString(d, 'kind', max: 40),
                id = backupString(d, 'contentId', max: 300);
            if (!const {'movie', 'post', 'cinema-movie'}.contains(kind) ||
                r.owner !=
                    (kind == 'cinema-movie' ? 'cinema:guest' : 'device')) {
              throw const BackupFailure('历史记录作用域无效');
            }
            final visited = DateTime.tryParse(
              backupString(d, 'visitedAt', max: 40),
            );
            if (visited == null || !visited.isUtc) {
              throw const BackupFailure('浏览时间无效');
            }
            history.putIfAbsent(kind, () => {})[id] =
                visited.microsecondsSinceEpoch;
            if (d['summary'] != null) {
              records['catalog-summary/$id'] = jsonEncode(
                backupSummary(d['summary']),
              );
            }
            if (kind == 'post' && d['reading'] != null) {
              records['forum-reading/$id'] = jsonEncode(
                backupMap(d['reading']),
              );
            }
          case 'online_favorites':
            if (r.kind == 'favorite') {
              if (!RegExp(
                    r'^(javbus|javdb):(movie|post|actress):[A-Za-z0-9_-]+$',
                  ).hasMatch(r.id) ||
                  !r.owner.startsWith(r.id.split(':').first)) {
                throw const BackupFailure('收藏归属无效');
              }
              favorites.putIfAbsent(r.owner, () => {}).add(r.id);
              if (d['summary'] != null) {
                records['catalog-summary/${r.id}'] = jsonEncode(
                  backupSummary(d['summary']),
                );
              }
            } else if (r.kind == 'favorite-playlists') {
              if (!RegExp(r'^(regular|fc2)(\.[A-Za-z0-9_-]+=*)?$')
                  .hasMatch(r.id)) {
                throw const BackupFailure('片单分类无效');
              }
              final value = backupString(d, 'value');
              try {
                FavoritePlaylist.decode(value);
              } catch (_) {
                throw const BackupFailure('片单资料无效');
              }
              records['favorite-playlists/${r.owner}/${r.id}'] = value;
            } else if (const {
              'favorite-time',
              'favorite-order',
              'favorite-action',
            }.contains(r.kind)) {
              records['${r.kind}/${r.owner}/${r.id}'] = backupString(
                d,
                'value',
              );
            } else if (r.kind == 'maker-follows') {
              if (!r.owner.startsWith('javbus:user:') || r.id != 'makers') {
                throw const BackupFailure('制作商关注归属无效');
              }
              records['maker-follows/${r.owner}'] = jsonEncode(
                backupMakerFollows(d['value']),
              );
            } else {
              throw const BackupFailure('收藏记录类型不受支持');
            }
          case 'maker_options':
            if (!r.owner.startsWith('javbus:user:') ||
                r.kind != 'options' ||
                r.id != 'makers') {
              throw const BackupFailure('制作商设置归属无效');
            }
            final key = 'maker-follows/${r.owner}', old = current.records[key];
            final value = old == null
                ? <String, dynamic>{'entries': <String, dynamic>{}}
                : backupMakerFollows(jsonDecode(old));
            final entries = backupMap(value['entries']);
            for (final e in backupMap(
              backupMakerFollows(d['value'])['entries'],
            ).entries) {
              final prior = backupMap(
                entries[e.key] ?? {'name': e.value['name'], 'followed': false},
              );
              for (final k in ['alias', 'prefixes']) {
                final field = prior[k];
                if (field == null ||
                    field == '' ||
                    (field is List && field.isEmpty) ||
                    preferBackup) {
                  prior[k] = e.value[k];
                } else if (jsonEncode(field) != jsonEncode(e.value[k])) {
                  conflicts++;
                }
              }
              entries[e.key] = prior;
            }
            value['entries'] = entries;
            replacements[key] = (before: old, after: jsonEncode(value));
          case 'searches':
          case 'settings':
            if (r.owner != 'device' ||
                r.kind != 'preference' ||
                !migratablePreference(r.id)) {
              throw const BackupFailure('偏好不在允许迁移的范围内');
            }
            final v = d['value'];
            if (v is! String &&
                v is! int &&
                v is! bool &&
                v is! double &&
                !(v is List && v.every((i) => i is String))) {
              throw const BackupFailure('偏好值类型无效');
            }
            validateBackupPreference(r.id, v);
            prefs[r.id] = v as Object;
          case 'local_media':
            if (r.kind == 'video' || r.kind == 'picture') continue;
            if (r.kind == 'progress' || r.kind == 'recent') {
              if (r.owner != 'device' || videoIds[r.id] == null) {
                throw const BackupFailure('播放记录引用无效');
              }
              final position = backupInt(d, 'positionMs');
              if (r.kind == 'progress') {
                records.putIfAbsent(
                  'local-media/progress/${videoIds[r.id]}',
                  () => '$position',
                );
              } else {
                records['local-media/recent-v1'] = jsonEncode({
                  'file': videoIds[r.id],
                  'position': position,
                  'duration': backupInt(d, 'durationMs'),
                });
              }
            } else if (r.kind == 'match') {
              final CatalogItem item;
              try {
                item = CacheSnapshots.decodeItem(backupMap(d['value']));
              } catch (_) {
                throw const BackupFailure('影片匹配摘要无效');
              }
              if (item.id != r.id ||
                  item.kind != ContentKind.movie ||
                  !linkedMatches.contains((r.owner, r.id))) {
                throw const BackupFailure('影片匹配摘要或归属无效');
              }
              final map = media['matches'] as Map;
              final values = backupMap(map[r.owner] ??= <String, dynamic>{});
              if (values.containsKey(r.id)) {
                if (jsonEncode(values[r.id]) == jsonEncode(d['value'])) {
                  duplicates++;
                } else {
                  conflicts++;
                }
              }
              if (preferBackup) values[r.id] = d['value'];
              values.putIfAbsent(r.id, () => d['value']);
              mediaChanged = true;
            } else if (r.kind == 'group' || r.kind == 'pictureGroup') {
              final ids = r.kind == 'group' ? videoIds : byPhoto;
              if (!RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(r.id)) {
                throw const BackupFailure('片单标识无效');
              }
              if (r.owner != 'device' &&
                  !r.owner.startsWith('javbus:user:') &&
                  !r.owner.startsWith('javdb:user:')) {
                throw const BackupFailure('片单归属无效');
              }
              final files = (d['files'] as List).cast<String>();
              if (files.any((id) => ids[id] == null)) {
                throw const BackupFailure('片单引用无效');
              }
              final map = media.putIfAbsent(
                r.kind == 'group' ? 'filmGroups' : 'imageGroups',
                () => <String, dynamic>{},
              ) as Map;
              final groups = List<dynamic>.from(map[r.owner] as List? ?? []);
              final previous = groups
                  .where((g) => (g as Map)['id'] == r.id)
                  .firstOrNull;
              if (preferBackup) {
                groups.removeWhere((g) => g['id'] == r.id);
                final members = files.map((id) => ids[id]!).toSet();
                for (final g in groups) {
                  g['files'] = (g['files'] as List)
                      .where((id) => !members.contains(id))
                      .toList();
                }
              }
              if (previous != null && !preferBackup) {
                final candidate = {
                  'id': r.id,
                  'name': backupString(d, 'name', max: 40),
                  'files': files.map((id) => ids[id]!).toList(),
                };
                if (appendMembers && previous['name'] == candidate['name']) {
                  final used = groups
                      .expand((g) => (g['files'] as List))
                      .toSet();
                  previous['files'] = [
                    ...previous['files'] as List,
                    ...(candidate['files'] as List).where(
                      (id) => !used.contains(id),
                    ),
                  ];
                  mediaChanged = true;
                } else if (jsonEncode(previous) == jsonEncode(candidate)) {
                  duplicates++;
                } else {
                  conflicts++;
                }
              } else {
                final taken = groups
                    .expand((g) => (g as Map)['files'] as List)
                    .toSet();
                final included = files
                    .map((id) => ids[id]!)
                    .where((id) => !taken.contains(id))
                    .toList();
                if (included.isNotEmpty) {
                  groups.add({
                    'id': r.id,
                    'name': backupString(d, 'name', max: 40),
                    'files': included,
                  });
                }
                map[r.owner] = groups;
                mediaChanged = true;
              }
            } else {
              throw const BackupFailure('本地影片记录类型无效');
            }
          default:
            throw const BackupFailure('请选择当前支持的独立模块');
        }
      }
    }
    if (mediaChanged) {
      media['directories'] = directories;
      media['videos'] = videos;
      // Keep the old order for untouched images, then append replacements
      // in archive order, as when removing and adding one photo at a time.
      media['images'] = [
        for (var i = 0; i < pictures.length; i++)
          if (!movedPhotos.containsKey(pictureIds[i])) pictures[i],
        ...addedPhotos,
      ];
      replacements['local-media/index-v1'] = (
        before: mediaRaw,
        after: jsonEncode(media),
      );
    }
    return (
      snapshot: LocalBackupSnapshot(
        records: records,
        drafts: drafts,
        favorites: favorites,
        history: history,
        replacements: replacements,
      ),
      preferences: prefs,
      conflicts: conflicts,
      duplicates: duplicates,
    );
  }
}
