abstract final class ForumTime {
  // UTC here carries the site's wall-clock fields, without applying device DST.
  static DateTime? parse(String? value) {
    final match = RegExp(
      r'^(?:发表于|發表於)?\s*(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?$',
    ).firstMatch(value?.trim() ?? '');
    if (match == null) return null;
    final parts = [for (var i = 1; i <= 6; i++) int.parse(match[i] ?? '0')];
    final date = DateTime.utc(
      parts[0],
      parts[1],
      parts[2],
      parts[3],
      parts[4],
      parts[5],
    );
    return date.year == parts[0] &&
            date.month == parts[1] &&
            date.day == parts[2] &&
            date.hour == parts[3] &&
            date.minute == parts[4] &&
            date.second == parts[5]
        ? date
        : null;
  }

  static String full(String value) {
    final date = parse(value);
    if (date == null) return value;
    String two(int n) => n.toString().padLeft(2, '0');
    final seconds = RegExp(r':\d{2}:\d{2}$').hasMatch(value.trim())
        ? ':${two(date.second)}'
        : '';
    return '${date.year}年${date.month}月${date.day}日 '
        '${two(date.hour)}:${two(date.minute)}$seconds';
  }

  static String label(String value, {DateTime? now}) {
    final date = parse(value);
    if (date == null) return value;
    if (now == null || date.isAfter(now)) return full(value);
    final age = now.difference(date);
    if (age.inSeconds < 60) return '刚刚';
    if (age.inMinutes < 60) return '${age.inMinutes} 分钟前';
    if (age.inHours < 24) return '${age.inHours} 小时前';
    if (age.inDays < 7) return '${age.inDays} 天前';
    return '${date.year == now.year ? '' : '${date.year}年'}'
        '${date.month}月${date.day}日';
  }

  /// Calibrate this response, not a universal site zone. Discuz truncates ages.
  static Duration? offset(
    DateTime? serverTime,
    Iterable<(String, String)> anchors, {
    Duration? previous,
  }) {
    if (serverTime == null) return null;
    // shortcut: modern quarter-hour zones only; widen if the site exposes others.
    var candidates = [for (var m = -12 * 60; m <= 14 * 60; m += 15) m];
    var used = false;
    for (final (absolute, relative) in anchors) {
      final date = parse(absolute);
      final match = RegExp(r'^(?:发表于|發表於)?\s*(\d+)\s*(秒|分钟|分鐘|小时|小時)前$')
          .firstMatch(relative.trim());
      if (date == null || match == null) continue;
      final unit = switch (match[2]) {
        '秒' => 1,
        '分钟' || '分鐘' => 60,
        _ => 3600,
      };
      final age = int.parse(match[1]!) * unit;
      final precision = RegExp(r':\d{2}:\d{2}$').hasMatch(absolute.trim())
          ? 1
          : 60;
      final lower = date.add(Duration(seconds: age));
      final upper = lower.add(Duration(seconds: unit + precision));
      candidates = candidates.where((m) {
        final now = serverTime.toUtc().add(Duration(minutes: m));
        return !now.isBefore(lower) && now.isBefore(upper);
      }).toList();
      used = true;
    }
    if (used && candidates.length == 1) {
      return Duration(minutes: candidates.single);
    }
    return previous != null && candidates.contains(previous.inMinutes)
        ? previous
        : null;
  }
}
