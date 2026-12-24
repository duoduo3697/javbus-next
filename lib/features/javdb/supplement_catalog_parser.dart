part of 'supplement_catalog.dart';

abstract final class _SupplementCatalogParser {
  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  static String? _image(Object? value) {
    final uri = Uri.tryParse(_text(value) ?? '');
    return uri != null &&
            uri.scheme == 'https' &&
            uri.port == 443 &&
            uri.userInfo.isEmpty &&
            const {'tp.mllsh.com', 'c0.jdbstatic.com'}.contains(uri.host)
        ? uri.toString()
        : null;
  }

  static String _id(Object? value) {
    if (value is! String || value.isEmpty) throw const CatalogFailure('内容标识无效');
    return javdbResourceId(value);
  }

  static CatalogItem movie(
    Map<String, dynamic> raw, {
    bool detail = false,
    bool fc2Only = true,
    int? zoneHint,
  }) {
    final internal = _id(raw['id']);
    final number = normalizeJavdbNumber(_text(raw['number']) ?? '');
    final fc2 = RegExp(r'^FC2-\d+$', caseSensitive: false).hasMatch(number);
    if (number.isEmpty ||
        (fc2Only && !fc2) ||
        (raw['type'] != null &&
            (fc2
                ? raw['type'] != 3
                : !const [0, 1, 2, 4].contains(raw['type'])))) {
      throw const CatalogFailure('影片范围不匹配');
    }
    final id = 'javdb:movie:$internal';
    final zone = fc2 ? 3 : raw['type'] as int? ?? zoneHint ?? 0;
    String scoped(String kind, String id) =>
        'javdb:$kind:${javdbResourceId(id)}${zone == 3 ? '' : ':$zone'}';
    final date = _text(raw['release_date']);
    final tags = [
      for (final t in raw['tags'] as List? ?? [])
        if (t is Map<String, dynamic> && _text(t['name']) != null)
          CatalogGenre(
            id: scoped('genre', '${t['id']}'),
            name: t['name'] as String,
          ),
    ];
    final related = <CatalogItem>[];
    final seen = {id};
    if (detail) {
      for (final row in raw['relative_movies'] as List? ?? []) {
        try {
          final item = movie(javdbObject(row), fc2Only: fc2, zoneHint: zone);
          if (!isRemovedOnlineContent(item) && seen.add(item.id)) {
            related.add(item);
          }
        } on Object {
          /* An optional bad recommendation cannot discard the film. */
        }
      }
    }
    final vendors = <String, CatalogVendor>{};
    for (final entry in {'maker': '制作商', 'series': '系列'}.entries) {
      if (_text(raw['${entry.key}_name']) case final name?) {
        if (_text(raw['${entry.key}_id']) case final key?) {
          vendors[entry.value] = CatalogVendor(
            id: scoped(entry.key, key),
            name: name,
          );
        }
      }
    }
    return CatalogItem(
      id: id,
      kind: ContentKind.movie,
      title: _text(raw['title']) ?? _text(raw['origin_title']) ?? number,
      subtitle: [number, ?date].join(' · '),
      body: '',
      pageUrl: 'https://javdb.com/v/$internal',
      coverUrl: _image(raw['thumb_url']) ?? _image(raw['cover_url']),
      movieCode: number,
      movieSource: fc2
          ? MovieSource.fc2
          : raw['type'] == null && zoneHint == null
          ? null
          : zone == 4
          ? MovieSource.anime
          : MovieSource.regular,
      releaseDate: date,
      tags: tags.map((t) => t.name).toList(),
      resourceTags: [if (raw['has_cnsub'] == true) '字幕'],
      movieInfo: !detail
          ? null
          : MovieInfo(
              fullCoverUrl: _image(raw['cover_url']),
              fields: {
                '识别码': number,
                '发行日期': ?date,
                if (raw['duration'] is num && (raw['duration'] as num) > 0)
                  '时长': '${raw['duration']} 分钟',
                for (final e in {
                  'director': '导演',
                  'maker': '制作商',
                  'publisher': '发行商',
                  'series': '系列',
                }.entries)
                  e.value: ?_text(raw['${e.key}_name']),
              },
              vendors: vendors,
              genres: tags,
              actresses: [
                for (final a in raw['actors'] as List? ?? [])
                  actor(javdbObject(a), zone: zone),
              ],
              images: [
                for (final i in raw['preview_images'] as List? ?? [])
                  if (i is Map<String, dynamic> &&
                      _image(i['thumb_url']) != null &&
                      _image(i['large_url']) != null)
                    MovieImage(
                      _image(i['thumb_url'])!,
                      _image(i['large_url'])!,
                    ),
              ],
              relatedMovies: related,
            ),
    );
  }

  static ActorWorkOptions _actorWorkOptions(Map<String, dynamic> data) {
    int? count(Object? value) {
      final n = num.tryParse('$value');
      return n != null && n.isFinite && n >= 0 && n == n.roundToDouble()
          ? n.toInt()
          : null;
    }

    return ActorWorkOptions(
      flags: {
        for (final row
            in (data['filter_tags'] as List? ?? const []).whereType<Map>())
          if (BrowseFilter.actorFlagLabels.containsKey(row['id']) &&
              row['name'] is String &&
              (row['name'] as String).trim().isNotEmpty)
            row['id'] as String: row['name'] as String,
      },
      genres: [
        for (final row in (data['tags'] as List? ?? const []).whereType<Map>())
          if (row['id'] is String &&
              RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(row['id'] as String) &&
              row['name'] is String &&
              (row['name'] as String).trim().isNotEmpty)
            CatalogGenre(
              id: row['id'] as String,
              name: row['name'] as String,
              count: count(row['videos_count']),
            ),
      ],
    );
  }

  static CatalogItem actor(
    Map<String, dynamic> raw, {
    Map<String, dynamic>? workMetadata,
    ContentPage? works,
    MovieRange worksRange = MovieRange.all,
    CatalogFailure? worksError,
    int zone = 3,
  }) {
    final id = _id(raw['id']);
    String? value(Object? input) {
      final text = input is String
          ? input.trim()
          : input is num && input.isFinite
          ? input.toString()
          : null;
      return text == null ||
              const {
                '',
                'N/A',
                'NULL',
                '--',
                '-',
                '—',
                '0000-00-00',
                '未知',
                '不详',
                '不詳',
              }.contains(text.toUpperCase())
          ? null
          : text;
    }

    String? positive(String key, {String suffix = ''}) {
      final text = value(raw[key]);
      if (text == null) return null;
      final number = num.tryParse(
        suffix.isEmpty
            ? text
            : text.replaceFirst(
                RegExp(r'\s*(?:cm|公分|厘米)$', caseSensitive: false),
                '',
              ),
      );
      if (number == null) return text;
      if (!number.isFinite || number <= 0) return null;
      return '${number == number.roundToDouble() ? number.toInt() : number}$suffix';
    }

    final name = value(raw['name']) ?? value(raw['name_zht']) ?? '演员';
    final traditionalName = value(raw['name_zht']);
    final aliases = raw['other_name'] is List
        ? (raw['other_name'] as List)
              .whereType<String>()
              .map(value)
              .whereType<String>()
              .where((alias) => alias != name)
              .toSet()
              .join('、')
        : value(raw['other_name']);
    final count = num.tryParse(value(raw['videos_count']) ?? '');
    final fields = <String, String>{
      if (traditionalName != name) '繁体名': ?traditionalName,
      if (aliases != name) '别名': ?value(aliases),
      '生日': ?value(raw['birthday']),
      '年龄': ?positive('age'),
      '血型': ?value(raw['blood_type']),
      '出生地': ?value(raw['birthplace']),
      '身高': ?positive('height', suffix: 'cm'),
      '罩杯': ?value(raw['cup']),
      '胸围': ?positive('bust', suffix: 'cm'),
      '腰围': ?positive('waist', suffix: 'cm'),
      '臀围': ?positive('hips', suffix: 'cm'),
      'Twitter': ?value(raw['twitter_id']),
      'Instagram': ?value(raw['instagram_id']),
      if (count != null &&
          count.isFinite &&
          count >= 0 &&
          count == count.roundToDouble())
        '作品总数': '${count.toInt()}',
    };
    return CatalogItem(
      id: 'javdb:actress:$id${zone == 3 ? '' : ':$zone'}',
      kind: ContentKind.actress,
      title: name,
      subtitle: '',
      body: '',
      pageUrl: 'https://javdb.com/actors/$id',
      coverUrl: _image(raw['avatar_url']),
      actressInfo: ActressInfo(
        fields: fields,
        workOptions: zone == 0 && workMetadata != null
            ? _actorWorkOptions(workMetadata)
            : null,
        firstWorks: works,
        worksRange: worksRange,
        worksError: worksError,
      ),
    );
  }
}
