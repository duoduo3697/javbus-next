/// Presentation of the site's existing numeric counters. Source fields remain
/// untouched; unfamiliar facts are retained beside the numeric statistics.
class ProfileStatistics {
  ProfileStatistics.fromFields(Map<String, String> source) {
    for (final entry in source.entries) {
      if (_group.hasMatch(entry.key)) {
        final remaining = <String>[];
        var parsed = false;
        for (final part in entry.value.split(RegExp(r'[|｜]'))) {
          final text = part.trim();
          if (text.isEmpty) continue;
          final pair = _counter.firstMatch(text);
          if (pair != null && _accept(pair[1]!.trim(), pair[2]!.trim())) {
            parsed = true;
          } else {
            remaining.add(text);
          }
        }
        if (!parsed) {
          fields[entry.key] = entry.value;
        } else if (remaining.isNotEmpty) {
          fields[entry.key] = remaining.join(' · ');
        }
      } else if (_individual.hasMatch(entry.key) &&
          _number.hasMatch(entry.value.trim()) &&
          _accept(entry.key, entry.value.trim())) {
        continue;
      } else {
        fields[entry.key] = entry.value;
      }
    }
  }

  final Map<String, String> counts = {};
  final Map<String, String> fields = {};

  bool _accept(String label, String value) {
    final previous = counts[label];
    if (previous != null && previous != value) return false;
    counts[label] = value;
    return true;
  }

  static final _group = RegExp(r'^(统计|統計)(信息|資訊|资料|資料)?$');
  static final _counter = RegExp(
    r'^([^\d|｜:：]{1,24}?)\s*[:：]?\s*(\d[\d,，]*(?:\.\d+)?\s*[万萬亿億kKmM]?)$',
  );
  static final _individual = RegExp(
    r'(^.{1,24}[数數]$)|^(主题|主題|回帖|帖子|发帖|發帖|好友|精华|精華|分享)$',
  );
  static final _number = RegExp(r'^\d[\d,，]*(?:\.\d+)?\s*[万萬亿億kKmM]?$');
}
