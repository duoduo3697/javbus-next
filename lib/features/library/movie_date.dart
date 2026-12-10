/// Release dates have calendar-day precision, without a time or site time zone.
abstract final class MovieDate {
  static DateTime? parse(String? value) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value ?? '');
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final date = DateTime.utc(year, month, day);
    return date.year == year && date.month == month && date.day == day
        ? date
        : null;
  }

  static String full(DateTime date) =>
      '${date.year}年${date.month}月${date.day}日';

  static String label(DateTime date, DateTime now) {
    final today = DateTime.utc(now.year, now.month, now.day);
    final age = today.difference(date).inDays;
    if (date.isAfter(today)) return full(date);
    if (age == 0) return '今天';
    if (age < 7) return '$age 天前';
    return '${date.year == today.year ? '' : '${date.year}年'}'
        '${date.month}月${date.day}日';
  }
}
