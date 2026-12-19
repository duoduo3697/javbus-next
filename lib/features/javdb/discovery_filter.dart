import 'javdb_models.dart';

enum DiscoveryKind { movies, top250, playback, recommendations }

/// Encoded in the existing feed filter so pagination and cache share one key.
class DiscoveryFilter {
  const DiscoveryFilter({
    this.kind = DiscoveryKind.movies,
    this.zone = JavdbZone.censored,
    this.period = JavdbPeriod.weekly,
    this.year,
  }) : recommendationPeriod = -1;
  const DiscoveryFilter.recommendations({int period = -1})
    : kind = DiscoveryKind.recommendations,
      recommendationPeriod = period,
      zone = null,
      period = JavdbPeriod.weekly,
      year = null;
  final DiscoveryKind kind;
  final JavdbZone? zone;
  final JavdbPeriod period;
  final int? year;
  final int recommendationPeriod;
  String get label => switch (kind) {
    DiscoveryKind.movies => '影片排行',
    DiscoveryKind.top250 => 'Top 250',
    DiscoveryKind.playback => '播放排行',
    DiscoveryKind.recommendations => '每周推荐',
  };
  String get periodLabel => switch (period) {
    JavdbPeriod.daily => '日榜',
    JavdbPeriod.weekly => '周榜',
    JavdbPeriod.monthly => '月榜',
  };
  String get zoneLabel => year != null
      ? '$year 年'
      : zone == JavdbZone.fc2
      ? 'FC2'
      : zone == null
      ? '全部影片'
      : '有码';
  List<String> get conditions => kind == DiscoveryKind.recommendations
      ? [if (recommendationPeriod != -1) '往期']
      : [
          if (kind != DiscoveryKind.movies) label,
          if (kind != DiscoveryKind.playback &&
              (zone != JavdbZone.censored || year != null))
            zoneLabel,
          if (kind != DiscoveryKind.top250 && period != JavdbPeriod.weekly)
            periodLabel,
        ];
  String get key => kind == DiscoveryKind.recommendations
      ? 'javdb:recommendations:$recommendationPeriod'
      : 'javdb:ranking:${kind.name}:${zone?.index ?? 'all'}:${period.name}:${year ?? ''}';

  static DiscoveryFilter parse(String key) {
    final parts = key.split(':');
    if (parts.length == 3 &&
        parts[0] == 'javdb' &&
        parts[1] == 'recommendations') {
      final issue = int.parse(parts[2]);
      if (issue != -1 && issue < 1) {
        throw const FormatException('Invalid issue');
      }
      return DiscoveryFilter.recommendations(period: issue);
    }
    if (parts.length != 6 || parts[0] != 'javdb' || parts[1] != 'ranking') {
      throw const FormatException('Invalid ranking filter');
    }
    final kind = DiscoveryKind.values.byName(parts[2]);
    final zone = switch (parts[3]) {
      '0' => JavdbZone.censored,
      '3' => JavdbZone.fc2,
      'all' => null,
      _ => throw const FormatException('Invalid ranking zone'),
    };
    final period = JavdbPeriod.values.byName(parts[4]);
    final year = parts[5].isEmpty ? null : int.parse(parts[5]);
    if (kind == DiscoveryKind.recommendations ||
        (year != null && (year < 1900 || year > DateTime.now().year)) ||
        (kind == DiscoveryKind.movies && (zone == null || year != null)) ||
        (kind == DiscoveryKind.playback && (zone != null || year != null)) ||
        (kind == DiscoveryKind.top250 &&
            (period != JavdbPeriod.weekly || (year != null && zone != null)))) {
      throw const FormatException('Invalid ranking combination');
    }
    return DiscoveryFilter(kind: kind, zone: zone, period: period, year: year);
  }
}
