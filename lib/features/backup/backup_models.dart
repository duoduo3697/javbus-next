import 'dart:convert';
import 'dart:math';

const backupFormat = 'io.github.jnext.backup';
const backupFormatVersion = 1;
const backupChoices = {
  'saved_images': '图片收藏',
  'local_media': '本地媒体',
  'reading_history': '历史记录',
  'drafts': '草稿',
  'settings': '个性化设置',
};
const backupDescriptions = {
  'saved_images': '论坛收藏的原图和 GIF',
  'local_media': '分组、影片匹配和播放进度',
  'reading_history': '浏览、搜索、阅读进度及访客观影记录',
  'drafts': '已保存的发帖和回复草稿',
  'settings': '外观、筛选偏好、制作商别名和番号前缀',
};
String categoryOf(String key) => switch (key) {
  'guest_library' || 'searches' => 'reading_history',
  'maker_options' => 'settings',
  'media_library' => 'local_media',
  _ => key,
};
bool searchPreference(String key) => key.startsWith('history.');
const backupModules = {
  'media_library': '本地媒体',
  'maker_options': '制作商设置',
  'searches': '搜索历史',
  'saved_images': '图片收藏',
  'local_media': '本地影片',
  'guest_library': '观影记录',
  'reading_history': '浏览历史',
  'drafts': '本机草稿',
  'pending_submissions': '待核对记录',
  'online_favorites': '站内收藏快照',
  'settings': '偏好设置',
};

String backupId() => List.generate(
  16,
  (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

class BackupFailure implements Exception {
  const BackupFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

Map<String, dynamic> backupMap(Object? value) {
  if (value is! Map<String, dynamic>) throw const BackupFailure('备份数据结构无效');
  return value;
}

String backupString(
  Map<String, dynamic> data,
  String key, {
  int max = 2000000,
}) {
  final v = data[key];
  if (v is! String || v.length > max) throw BackupFailure('备份字段 $key 无效');
  return v;
}

int backupInt(
  Map<String, dynamic> data,
  String key, {
  int max = 0x7fffffffffffffff,
}) {
  final v = data[key];
  if (v is! int || v < 0 || v > max) throw BackupFailure('备份字段 $key 无效');
  return v;
}

bool validBackupOwner(String owner) =>
    const {'device', 'cinema:guest', 'javbus:guest', 'guest'}.contains(owner) ||
    RegExp(r'^(javbus|javdb):user:[A-Za-z0-9_-]+$').hasMatch(owner);

class BackupRecord {
  const BackupRecord(this.owner, this.id, this.kind, this.data);
  final String owner, id, kind;
  final Map<String, dynamic> data;
  String get identity => jsonEncode([owner, kind, id]);
  Map<String, dynamic> toJson() => {
    'ownerId': owner,
    'recordId': id,
    'kind': kind,
    'data': data,
  };
  factory BackupRecord.fromJson(Object? value) {
    final map = backupMap(value);
    final owner = backupString(map, 'ownerId', max: 300);
    if (!validBackupOwner(owner)) throw const BackupFailure('备份账号归属无效');
    return BackupRecord(
      owner,
      backupString(map, 'recordId', max: 8000),
      backupString(map, 'kind', max: 80),
      backupMap(map['data']),
    );
  }
}

class BackupBundle {
  BackupBundle({
    required this.id,
    required this.created,
    required this.updated,
    this.revision = 1,
    this.modules = const {},
    this.omissions = const [],
    this.unsupported = const [],
    this.sourcePath,
  });
  final String id, created, updated;
  final int revision;
  final Map<String, List<BackupRecord>> modules;
  final List<String> omissions, unsupported;
  final String? sourcePath;
  bool get partial => omissions.isNotEmpty;
  BackupBundle withModules(Map<String, List<BackupRecord>> values) =>
      BackupBundle(
        id: id,
        created: created,
        updated: updated,
        revision: revision,
        modules: values,
        omissions: omissions,
        unsupported: unsupported,
        sourcePath: sourcePath,
      );
  Set<String> get owners => {
    ...modules.values.expand((r) => r.map((v) => v.owner)),
    for (final r in (modules['local_media'] ?? <BackupRecord>[]).followedBy(
      modules['media_library'] ?? [],
    ))
      if (r.kind == 'video' && r.data['bindings'] is Map)
        ...(r.data['bindings'] as Map).keys.cast<String>(),
  };
  int get count => modules.values.fold(0, (n, r) => n + r.length);
}

class BackupPlan {
  const BackupPlan({
    required this.id,
    required this.name,
    required this.owners,
    required this.modules,
    this.folder = '',
    this.folderName = '',
    this.allOwners = false,
    this.includePictures = false,
    this.includeVideos = true,
    this.update = true,
    this.automatic = false,
    this.frequency = 'daily',
    this.weekday = 7,
    this.day = 1,
    this.hour = 2,
    this.minute = 0,
    this.charging = false,
    this.keep = 0,
    this.selectedVideos = const [],
    this.lastFile,
    this.lastRun,
    this.status,
    this.scheduledAt,
    this.files = const [],
  });
  final String id, name, folder, folderName, frequency;
  final List<String> owners, modules, selectedVideos;
  final bool allOwners, includePictures, includeVideos;
  final bool update, automatic, charging;
  final int weekday, day, hour, minute, keep;
  final String? lastFile, lastRun, status, scheduledAt;
  final List<Map<String, dynamic>> files;
  DateTime next(DateTime now) {
    var due = DateTime(now.year, now.month, now.day, hour, minute);
    if (frequency == 'monthly') {
      due = DateTime(now.year, now.month, day.clamp(1, 28), hour, minute);
      if (!due.isAfter(now)) {
        due = DateTime(now.year, now.month + 1, day.clamp(1, 28), hour, minute);
      }
    } else if (frequency == 'weekly') {
      due = DateTime(
        now.year,
        now.month,
        now.day + (weekday - due.weekday + 7) % 7,
        hour,
        minute,
      );
      if (!due.isAfter(now)) {
        due = DateTime(due.year, due.month, due.day + 7, hour, minute);
      }
    } else if (!due.isAfter(now)) {
      due = DateTime(now.year, now.month, now.day + 1, hour, minute);
    }
    return due;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'owners': owners,
    'modules': modules,
    'folder': folder,
    'folderName': folderName,
    'allOwners': allOwners,
    'includePictures': includePictures,
    'includeVideos': includeVideos,
    'update': update,
    'automatic': automatic,
    'frequency': frequency,
    'weekday': weekday,
    'day': day,
    'hour': hour,
    'minute': minute,
    'charging': charging,
    'keep': keep,
    'selectedVideos': selectedVideos,
    'lastFile': lastFile,
    'lastRun': lastRun,
    'status': status,
    'scheduledAt': scheduledAt,
    'files': files,
  };
  factory BackupPlan.fromJson(Object? value) {
    final j = backupMap(value);
    return BackupPlan(
      id: j['id'] as String,
      name: j['name'] as String,
      owners: (j['owners'] as List).cast<String>(),
      modules: (j['modules'] as List).cast<String>(),
      folder: j['folder'] as String? ?? '',
      folderName: j['folderName'] as String? ?? '',
      allOwners: j['allOwners'] == true,
      includePictures: j['includePictures'] == true,
      includeVideos: j['includeVideos'] != false,
      update: j['update'] as bool? ?? true,
      automatic: j['automatic'] as bool? ?? false,
      frequency: j['frequency'] as String? ?? 'daily',
      weekday: j['weekday'] as int? ?? 7,
      day: j['day'] as int? ?? 1,
      hour: j['hour'] as int? ?? 2,
      minute: j['minute'] as int? ?? 0,
      charging: j['charging'] as bool? ?? false,
      keep: j['keep'] as int? ?? 0,
      selectedVideos: (j['selectedVideos'] as List? ?? []).cast<String>(),
      lastFile: j['lastFile'] as String?,
      lastRun: j['lastRun'] as String?,
      status: j['status'] as String?,
      scheduledAt: j['scheduledAt'] as String?,
      files: (j['files'] as List? ?? [])
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList(),
    );
  }
  BackupPlan change(Map<String, dynamic> changes) =>
      BackupPlan.fromJson({...toJson(), ...changes});
}

String backupBytes(int bytes) => bytes >= 1000000000
    ? '${(bytes / 1000000000).toStringAsFixed(2)} GB'
    : bytes >= 1000000
    ? '${(bytes / 1000000).toStringAsFixed(1)} MB'
    : bytes >= 1000
    ? '${(bytes / 1000).toStringAsFixed(1)} KB'
    : '$bytes B';
