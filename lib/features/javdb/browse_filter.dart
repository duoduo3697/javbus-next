import 'dart:convert';

import 'javdb_models.dart';

enum BrowseSort { release, oldest, update, score, hit, wantWatch, watched }

class BrowseFilter {
  const BrowseFilter({
    required this.zone,
    this.flags = const [],
    this.tags = const {},
    this.year,
    this.month,
    this.sort = BrowseSort.release,
    this.entity,
  });
  final BrowseEntity? entity;
  final int zone;
  final List<String> flags;

  /// Names are saved with IDs so condition summaries need no extra requests.
  final Map<String, String> tags;
  final int? year, month;
  final BrowseSort sort;
  String get title => zone == 0 ? '有码' : 'FC2';
  String get sortLabel => sortLabels[sort]!;
  static const flagLabels = {
    'm': '已有磁力',
    'c': '含字幕',
    's': '单体影片',
    'i': '含预览图',
    'k': 'LTX破解可播放',
  };
  static const actorFlagLabels = {
    'p': '可播放',
    'k': 'LTX破解可播放',
    's': '单体作品',
    'm': '含磁链',
    'l': '含LTX破解磁链',
    'c': '含字幕',
  };
  bool get isActor => entity?.kind == 'actor';
  Set<String> get allowedFlags => isActor
      ? actorFlagLabels.keys.toSet()
      : entity != null
      ? {'m', 'c'}
      : {
          for (final f in flagLabels.keys)
            if (f != 'k' || zone == 0) f,
        };
  List<BrowseSort> get allowedSorts => isActor
      ? [
          BrowseSort.release,
          BrowseSort.score,
          BrowseSort.hit,
          BrowseSort.wantWatch,
          BrowseSort.watched,
        ]
      : entity == null
      ? [
          BrowseSort.release,
          BrowseSort.oldest,
          BrowseSort.update,
          BrowseSort.score,
          BrowseSort.hit,
        ]
      : entity?.kind == 'maker'
      ? [BrowseSort.release, BrowseSort.oldest, BrowseSort.score]
      : entity?.kind == 'series'
      ? [BrowseSort.release, BrowseSort.score]
      : [BrowseSort.release];
  static const sortLabels = {
    BrowseSort.release: '发行日期从新到旧',
    BrowseSort.oldest: '发行日期从旧到新',
    BrowseSort.update: '磁力更新时间',
    BrowseSort.score: '评分',
    BrowseSort.hit: '热度',
    BrowseSort.wantWatch: '想看人数',
    BrowseSort.watched: '看过人数',
  };
  JavdbZone get apiZone => zone == 0 ? JavdbZone.censored : JavdbZone.fc2;
  String get apiSort => switch (sort) {
    BrowseSort.oldest => 'release',
    BrowseSort.wantWatch => 'want_watch_count',
    BrowseSort.watched => 'watched_count',
    _ => sort.name,
  };
  bool get ascending => sort == BrowseSort.oldest;
  List<String> get conditions =>
      conditionsWithFlags(isActor ? actorFlagLabels : flagLabels);
  List<String> conditionsWithFlags(Map<String, String> labels) => [
    for (final f in flags)
      labels[f] ?? (isActor ? actorFlagLabels : flagLabels)[f]!,
    if (sort != BrowseSort.release) sortLabel,
    if (year != null) '$year 年',
    if (month != null) '$month 月',
    ...tags.values,
  ];
  BrowseFilter copyWith({
    List<String>? flags,
    Map<String, String>? tags,
    int? year,
    int? month,
    BrowseSort? sort,
    bool clearYear = false,
    bool clearMonth = false,
  }) => BrowseFilter(
    zone: zone,
    flags: flags ?? this.flags,
    tags: tags ?? this.tags,
    year: clearYear ? null : year ?? this.year,
    month: clearMonth ? null : month ?? this.month,
    sort: sort ?? this.sort,
    entity: entity,
  );
  Map<String, dynamic> toJson() => {
    if (entity != null) 'entity': entity!.toJson(),
    'zone': zone,
    'flags': [...flags]..sort(),
    'tags': {for (final id in tags.keys.toList()..sort()) id: tags[id]},
    'year': year,
    'month': month,
    'sort': sort.name,
  };
  String get key => 'javdb:browse:${Uri.encodeComponent(jsonEncode(toJson()))}';
  static BrowseFilter parse(String key) {
    if (!key.startsWith('javdb:browse:')) {
      throw const FormatException('Invalid browse filter');
    }
    final j = jsonDecode(
      Uri.decodeComponent(key.substring(13)),
    ) as Map<String, dynamic>;
    final zone = j['zone'] as int;
    final flags = List<String>.from(j['flags'] as List);
    final tags = Map<String, String>.from(j['tags'] as Map);
    final year = j['year'] as int?, month = j['month'] as int?;
    if (!const [0, 3].contains(zone) ||
        flags.toSet().length != flags.length ||
        flags.any(
          (f) => !{...flagLabels.keys, ...actorFlagLabels.keys}.contains(f),
        ) ||
        tags.length > 200 ||
        tags.entries.any(
          (e) =>
              !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(e.key) ||
              e.value.isEmpty ||
              e.value.length > 120,
        ) ||
        (year != null && (year < 1900 || year > 9999)) ||
        (month != null && (month < 1 || month > 12))) {
      throw const FormatException('Invalid browse conditions');
    }
    final entity = j['entity'] == null ? null : BrowseEntity.parse(j['entity']);
    final sort = BrowseSort.values.byName(j['sort'] as String);
    final candidate = BrowseFilter(
      zone: zone,
      entity: entity,
      flags: flags,
      tags: tags,
      year: year,
      month: month,
      sort: sort,
    );
    if (flags.any((f) => !candidate.allowedFlags.contains(f)) ||
        !candidate.allowedSorts.contains(sort) ||
        (entity != null &&
            ((zone == 3 && entity.kind != 'maker') ||
                year != null ||
                month != null))) {
      throw const FormatException('Unsupported browse conditions');
    }
    return candidate;
  }
}

class BrowseTagGroup {
  const BrowseTagGroup(this.id, this.name, this.items);
  final String id, name;
  final Map<String, String> items;
  static List<BrowseTagGroup> parse(List<Map<String, dynamic>> rows) => [
    for (final group in rows)
      if (const [
        'main',
        'year',
        'month',
        'tag',
        'subject',
        'role',
        'behavior',
        'play_method',
        'category',
        'body',
        'cloth',
        'other',
      ].contains(group['category_id']))
        BrowseTagGroup(
          group['category_id'] as String,
          group['category'] as String,
          {
            for (final t in (group['tags'] as List).cast<Map>())
              if (group['category_id'] != 'main' ||
                  BrowseFilter.flagLabels.containsKey(t['id']))
                javdbResourceId(t['id'] as String): t['name'] as String,
          },
        ),
  ];
}

class BrowseEntity {
  const BrowseEntity(this.kind, this.id, this.name);
  final String kind, id, name;
  Map<String, String> toJson() => {'kind': kind, 'id': id, 'name': name};
  static BrowseEntity parse(dynamic value) {
    final j = Map<String, dynamic>.from(value as Map);
    if (!const ['maker', 'series', 'actor'].contains(j['kind']) ||
        j['id'] is! String ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(j['id'] as String) ||
        j['name'] is! String ||
        (j['name'] as String).isEmpty ||
        (j['name'] as String).length > 120) {
      throw const FormatException('Invalid browse entity');
    }
    return BrowseEntity(
      j['kind'] as String,
      j['id'] as String,
      j['name'] as String,
    );
  }
}
