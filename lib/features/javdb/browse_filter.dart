import 'dart:convert';

import 'javdb_models.dart';

enum BrowseSort { release, oldest, update, score, hit }

class BrowseFilter {
  const BrowseFilter({
    required this.zone,
    this.flags = const [],
    this.tags = const {},
    this.year,
    this.month,
    this.sort = BrowseSort.release,
  });
  final int zone;
  final List<String> flags;

  /// Names are saved with IDs so condition summaries need no extra requests.
  final Map<String, String> tags;
  final int? year, month;
  final BrowseSort sort;
  String get title => zone == 3 ? 'FC2' : '动漫';
  String get sortLabel => sortLabels[sort]!;
  static const flagLabels = {'m': '已有磁力', 'c': '含字幕', 's': '单体影片', 'i': '含预览图'};
  static const sortLabels = {
    BrowseSort.release: '发行日期从新到旧',
    BrowseSort.oldest: '发行日期从旧到新',
    BrowseSort.update: '磁力更新时间',
    BrowseSort.score: '评分',
    BrowseSort.hit: '热度',
  };
  JavdbZone get apiZone => zone == 3 ? JavdbZone.fc2 : JavdbZone.anime;
  String get apiSort => sort == BrowseSort.oldest ? 'release' : sort.name;
  bool get ascending => sort == BrowseSort.oldest;
  List<String> get conditions => [
    for (final f in flags) flagLabels[f]!,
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
  );
  Map<String, dynamic> toJson() => {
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
    if (!const [3, 4].contains(zone) ||
        flags.toSet().length != flags.length ||
        flags.any((f) => !flagLabels.containsKey(f)) ||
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
    return BrowseFilter(
      zone: zone,
      flags: flags,
      tags: tags,
      year: year,
      month: month,
      sort: BrowseSort.values.byName(j['sort'] as String),
    );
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
