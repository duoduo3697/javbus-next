part of 'backup_repository.dart';

// Logical categories are independent of the v1 wire module names.
BackupBundle importable(BackupBundle source) {
  final groups = <String, List<BackupRecord>>{};
  for (final e in source.modules.entries) {
    if (e.key == 'pending_submissions') continue;
    for (var r in e.value) {
      var key = e.key;
      if (key == 'online_favorites') {
        if (r.kind != 'maker-follows') continue;
        final entry = makerPreferences(r.owner, r.data['value']);
        if (entry == null) continue;
        r = entry;
        key = 'maker_options';
      }
      if (key == 'settings' && searchPreference(r.id)) key = 'searches';
      (groups[key] ??= []).add(r);
    }
  }
  return source.withModules(groups);
}

bool isAsset(BackupRecord r) => r.kind == 'video' || r.kind == 'picture';
List<BackupRecord> assetsOf(BackupBundle bundle) => [
  for (final k in ['local_media', 'media_library'])
    for (final r in bundle.modules[k] ?? <BackupRecord>[])
      if (isAsset(r)) r,
];

class BackupEstimate {
  final counts = <String, int>{};
  int originals = 0, videoBytes = 0, pictureBytes = 0, pictures = 0, videos = 0;
  int bytes(BackupPlan p) =>
      (p.modules.contains('saved_images') ? originals : 0) +
      (p.modules.contains('local_media')
          ? ((p.includeVideos ? videoBytes : 0) +
                (p.includePictures ? pictureBytes : 0))
          : 0);
}

class MediaLinks {
  final matched = <String, String>{};
  final candidates = <String, List<LocalVideo>>{};
  final unresolved = <String, String>{};
  Set<String> copyKinds = {'video', 'picture'};
  void choose(String key, LocalVideo? value) {
    if (value == null) {
      matched.remove(key);
    } else {
      matched.removeWhere((id, target) => target == value.id);
      matched[key] = value.id;
    }
  }

  bool copy(BackupRecord r) =>
      r.data['mediaPath'] != null &&
      copyKinds.contains(r.kind) &&
      !matched.containsKey(r.id);
  bool pending(BackupRecord r) => !matched.containsKey(r.id) && !copy(r);
}

class RestorePreview {
  int added = 0, duplicates = 0, repaired = 0, space = 0;
  final differences = <({String title, String local, String incoming})>[];
  void compare(String label, Object? old, Object? value) {
    if (old == null) {
      added++;
      return;
    }
    if (jsonEncode(old) == jsonEncode(value)) {
      duplicates++;
      return;
    }
    final descriptive = label == '外观' || label == '卡片大小' || label == '影片播放进度';
    differences.add((
      title: label,
      local: descriptive ? '$old' : '当前内容',
      incoming: descriptive ? '$value' : '备份内容',
    ));
  }
}

String _imageKey(BackupRecord r) => backupIdentity([r.owner, r.id]);
String _imageName(BackupRecord r) =>
    '${_imageKey(r).substring(0, 32)}.${(r.data['mediaPath'] as String).split('.').last}';
Map<String, SavedPostImage> _imageIndex(
  LocalBackupSnapshot current,
  Iterable<BackupRecord> images,
) {
  final owners = {
    for (final r in images) 'saved-images/${backupScope(r.owner)}/': r.owner,
  };
  final result = <String, SavedPostImage>{};
  for (final e in current.records.entries) {
    if (!e.key.startsWith('saved-images/')) continue;
    final prefix = e.key.substring(0, e.key.lastIndexOf('/') + 1);
    final owner = owners[prefix];
    if (owner == null) continue;
    final img = SavedPostImage.fromJson(backupMap(jsonDecode(e.value)));
    if (e.key != '$prefix${img.file}') throw const BackupFailure('图片索引无效');
    result[jsonEncode([
          owner,
          'image',
          jsonEncode([img.post.id, img.url]),
        ])] =
        img;
  }
  return result;
}

Future<String> _digest(File f) async =>
    (await sha256.bind(f.openRead()).first).toString();

Future<bool> _brokenImage(File target, String extension) async {
  final file = await target.open();
  try {
    return originalImageExtension(await file.read(64)) != extension;
  } on FormatException {
    return true;
  } finally {
    await file.close();
  }
}

extension BackupPreparation on BackupRepository {
  Future<BackupEstimate> estimate(BackupPlan plan) async {
    final s = await data.storage.backupSnapshot(), e = BackupEstimate();
    final index = backupMap(
      jsonDecode(s.records['local-media/index-v1'] ?? '{}'),
    );
    for (final kind in ['images', 'videos']) {
      for (final raw in index[kind] as List? ?? []) {
        final v = LocalVideo.fromJson(backupMap(raw));
        if (v.isImage) {
          e.pictures++;
          e.pictureBytes += v.bytes;
        } else if (plan.selectedVideos.isEmpty ||
            plan.selectedVideos.contains(v.id)) {
          e.videos++;
          e.videoBytes += v.bytes;
        }
      }
    }
    final saved = s.records.entries.where(
      (e) => e.key.startsWith('saved-images/'),
    );
    final root = saved.isEmpty ? null : await data.images.directory();
    for (final row in saved) {
      final file = SavedPostImage.fromJson(backupMap(jsonDecode(row.value)))
          .file;
      final scope = row.key.split('/')[1];
      if (RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(scope)) {
        e.originals += (await File(
          '${root!.path}/$scope/$file',
        ).stat()).size.clamp(0, 1 << 52);
      }
    }
    final pref = data.preferences.getKeys().where(migratablePreference);
    e.counts.addAll({
      'local_media': e.videos + e.pictures,
      'saved_images': saved.length,
      'drafts': s.drafts.length,
      'reading_history':
          s.history.values.fold<int>(0, (n, v) => n + v.length) +
          s.records.keys
              .where(
                (k) =>
                    k.startsWith('cinema/entry/') ||
                    k.startsWith('cinema/favorite/'),
              )
              .length +
          pref.where(searchPreference).length,
      'settings':
          pref.where((k) => !searchPreference(k)).length +
          s.records.entries
              .where(
                (r) =>
                    r.key.startsWith('maker-follows/') &&
                    makerPreferences(
                          r.key.split('/').last,
                          jsonDecode(r.value),
                        ) !=
                        null,
              )
              .length,
    });
    return e;
  }

  Future<MediaLinks> resolveMedia(BackupBundle bundle) async {
    final assets = assetsOf(bundle);
    if (assets.isEmpty) return MediaLinks();
    final current = await data.storage.backupSnapshot(), out = MediaLinks();
    final map = backupMap(
      jsonDecode(current.records['local-media/index-v1'] ?? '{}'),
    );
    final byId = <String, LocalVideo>{}, byName = <String, List<LocalVideo>>{};
    for (final key in ['videos', 'images']) {
      for (final raw in map[key] as List? ?? []) {
        final v = LocalVideo.fromJson(backupMap(raw));
        if (!v.available) continue;
        byId[current.records['backup-media-id/${v.id}'] ??
                backupIdentity(['video', v.id])] =
            v;
        (byName[jsonEncode([v.name, v.bytes])] ??= []).add(v);
      }
    }
    for (final r in assets) {
      final exact = byId[r.id];
      if (exact != null) {
        try {
          if (await platform.mediaAvailable(exact.directory, exact.file)) {
            out.matched[r.id] = exact.id;
            continue;
          }
        } catch (_) {}
      }
      final matches =
          byName[jsonEncode([r.data['name'], r.data['bytes']])] ?? [];
      out.candidates[r.id] = [
        for (final v in matches)
          if (v != exact) v,
      ];
      out.unresolved[r.id] = r.data['name'] as String;
    }
    final taken = out.matched.values.toSet();
    final uses = <String, int>{};
    for (final list in out.candidates.values) {
      for (final v in list) {
        uses[v.id] = (uses[v.id] ?? 0) + 1;
      }
    }
    for (final r in assets) {
      final list = out.candidates[r.id];
      if (list == null ||
          list.length != 1 ||
          taken.contains(list.single.id) ||
          uses[list.single.id] != 1) {
        continue;
      }
      final v = list.single;
      if (r.data['parent'] != v.parent ||
          v.bytes <= 0 ||
          r.data['mediaPath'] != null) {
        continue;
      }
      try {
        if (await platform.mediaAvailable(v.directory, v.file)) {
          out.matched[r.id] = v.id;
        }
      } catch (_) {}
    }
    return out;
  }

  Future<RestorePreview> preview(
    BackupBundle bundle,
    Set<String> selected,
    MediaLinks links,
  ) async {
    final current = await data.storage.backupSnapshot();
    final result = RestorePreview();
    final rows = selected.contains('saved_images')
        ? bundle.modules['saved_images'] ?? <BackupRecord>[]
        : <BackupRecord>[];
    final resolveImage = data.images.batchFileResolver();
    final index = _imageIndex(current, rows);
    for (final r in rows) {
      final image = index[r.identity];
      if (image == null) {
        result.added++;
        continue;
      }
      final f = await resolveImage(r.owner, image);
      if (!await f.exists() || await f.length() == 0) {
        result.repaired++;
        continue;
      }
      if (await _digest(f) == r.data['fileId']) {
        result.duplicates++;
      } else {
        if (await _brokenImage(f, image.file.split('.').last)) {
          result.repaired++;
        } else {
          result.compare('收藏图片', '当前文件', '备份原图');
        }
      }
    }
    final library = backupMap(
      jsonDecode(current.records['local-media/index-v1'] ?? '{}'),
    );
    final videos = {
      for (final raw in library['videos'] as List? ?? [])
        LocalVideo.fromJson(backupMap(raw)).id: raw,
    };
    for (final m in selected) {
      for (final r in bundle.modules[m] ?? <BackupRecord>[]) {
        final d = r.data;
        switch (m) {
          case 'settings':
          case 'searches':
            result.compare(
              switch (r.id) {
                'theme' => '外观',
                'movieCardSize' => '卡片大小',
                _ => backupModules[m]!,
              },
              data.preferences.get(r.id),
              d['value'],
            );
          case 'drafts':
            result.compare(
              '草稿',
              current.drafts['${r.owner}:${r.id}'],
              jsonEncode(d['value']),
            );
          case 'reading_history':
            if (current.history[d['kind']]?.containsKey(d['contentId']) ==
                true) {
              result.duplicates++;
            } else {
              result.added++;
            }
          case 'guest_library':
            result.compare(
              '访客观影记录',
              current.records['cinema/${r.id}'],
              jsonEncode(d['value']),
            );
          case 'maker_options':
            final raw = current.records['maker-follows/${r.owner}'];
            final prior = raw == null
                ? {}
                : backupMap(jsonDecode(raw))['entries'] as Map;
            for (final e in backupMap(d['value']['entries']).entries) {
              for (final key in ['alias', 'prefixes']) {
                final before = prior[e.key]?[key], after = e.value[key];
                if (after == '' || after is List && after.isEmpty) continue;
                result.compare(
                  key == 'alias' ? '制作商别名' : '番号前缀',
                  before == '' || before is List && before.isEmpty
                      ? null
                      : before,
                  after,
                );
              }
            }
          case 'local_media':
          case 'media_library':
            if (isAsset(r)) {
              if (links.copy(r)) {
                result.added++;
              } else if (!links.pending(r)) {
                result.duplicates++;
                final local = videos[links.matched[r.id]]?['bindings'];
                if (r.kind == 'video' && local != null) {
                  for (final binding in backupMap(d['bindings']).entries) {
                    final old = local[binding.key];
                    if (old != null && old != binding.value) {
                      result.compare('影片匹配', old, binding.value);
                    }
                  }
                }
              }
            } else if (r.kind == 'group' || r.kind == 'pictureGroup') {
              final key = r.kind == 'group' ? 'filmGroups' : 'imageGroups';
              final groups = library[key]?[r.owner] as List? ?? [];
              final members = [
                for (final id in d['files'] as List)
                  if (links.matched[id] != null) links.matched[id]!,
              ];
              final prior = groups.where((g) => g['id'] == r.id).firstOrNull;
              final taken = groups.any(
                (g) =>
                    g['id'] != r.id &&
                    (g['files'] as List).any(members.contains),
              );
              if (taken ||
                  prior != null &&
                      (prior['name'] != d['name'] ||
                          jsonEncode(prior['files']) != jsonEncode(members))) {
                result.compare(
                  r.kind == 'group' ? '影片分组' : '图片分组',
                  '当前分组',
                  '备份分组',
                );
              }
            } else if (r.kind == 'progress' &&
                links.matched.containsKey(r.id)) {
              final key = 'local-media/progress/${links.matched[r.id]}';
              final before = int.tryParse(current.records[key] ?? '');
              if (before != null && before != d['positionMs']) {
                result.compare('影片播放进度', '$before 毫秒', '${d['positionMs']} 毫秒');
              }
            }
        }
      }
    }
    result.space = await restoreSpace(bundle, selected, links);
    return result;
  }

  Future<int> restoreSpace(
    BackupBundle bundle,
    Set<String> selected,
    MediaLinks links,
  ) async {
    var bytes = 0;
    for (final key in selected) {
      for (final r in bundle.modules[key] ?? <BackupRecord>[]) {
        if (r.data['mediaPath'] == null || isAsset(r) && !links.copy(r)) {
          continue;
        }
        final length = r.data['bytes'] as int?;
        if (length == null) {
          return (await File(bundle.sourcePath!).length()) * 2 +
              64 * 1024 * 1024;
        }
        bytes += length;
      }
    }
    return bytes * 2 + 64 * 1024 * 1024;
  }
}

// Keep unresolved references out of the live media index. They are retried
// without copying originals or requiring the old archive to stay mounted.
BackupBundle _linkedBundle(
  BackupBundle bundle,
  MediaLinks links, {
  bool pending = false,
}) {
  final media = assetsOf(bundle);
  final ids = {
    for (final r in media)
      if (links.pending(r) == pending) r.id,
  };
  final all = {for (final r in media) r.id};
  if (all.length != media.length) throw const BackupFailure('媒体记录重复');
  late final linkedMatches = <(String, String)>{
    for (final video in media)
      if (video.kind == 'video' && ids.contains(video.id))
        if (video.data['bindings'] case final Map<String, dynamic> bindings)
          for (final binding in bindings.entries)
            if (binding.value is String) (binding.key, binding.value as String),
  };
  final result = <BackupRecord>[];
  for (final key in ['local_media', 'media_library']) {
    for (final r in bundle.modules[key] ?? <BackupRecord>[]) {
      if (r.kind == 'group' || r.kind == 'pictureGroup') {
        final files = (r.data['files'] as List).cast<String>();
        if (!all.containsAll(files)) throw const BackupFailure('分组引用无效');
        final retained = files.where(ids.contains).toList();
        if (retained.isNotEmpty) {
          result.add(
            BackupRecord(r.owner, r.id, r.kind, {...r.data, 'files': retained}),
          );
        }
      } else if (r.kind == 'match') {
        if (linkedMatches.contains((r.owner, r.id))) result.add(r);
      } else if (ids.contains(r.id)) {
        result.add(
          pending
              ? BackupRecord(
                  r.owner,
                  r.id,
                  r.kind,
                  {...r.data}
                    ..remove('mediaPath')
                    ..remove('fileId'),
                )
              : r,
        );
      } else if (!all.contains(r.id)) {
        throw const BackupFailure('媒体引用无效');
      }
    }
  }
  final modules = pending
      ? <String, List<BackupRecord>>{}
      : {...bundle.modules};
  modules.remove('media_library');
  modules['local_media'] = result;
  return bundle.withModules(modules);
}
