final _code = RegExp(
  r'FC2[-_－–— ]?(?:PPV[-_－–— ]?)?[0-9]{5,8}|[A-Z]{2,6}[-_－–— ]?[0-9]{2,5}',
  caseSensitive: false,
);
final _word = RegExp(r'[A-Za-z0-9_]');
final _url = RegExp(
  r'''(?:[a-z][a-z0-9+.-]*://|magnet:\?|(?:[a-z0-9-]+\.)+[a-z]{2,}/)[^\s<>"']+''',
  caseSensitive: false,
);
const _technical = {
  'SHA',
  'MD',
  'UTF',
  'ISO',
  'HTTP',
  'HTTPS',
  'FTP',
  'API',
  'HTML',
  'HEVC',
  'MP',
};

/// Conservative text candidates, not proof that the library contains a movie.
Iterable<({int start, int end, String query})> movieCodeRanges(
  String text,
) sync* {
  final urls = _url.allMatches(text).toList();
  for (final match in _code.allMatches(text)) {
    if ((match.start > 0 && _word.hasMatch(text[match.start - 1])) ||
        (match.end < text.length && _word.hasMatch(text[match.end])) ||
        urls.any((url) => match.start >= url.start && match.start < url.end)) {
      continue;
    }
    final value = match[0]!.toUpperCase();
    final prefix = RegExp(r'^[A-Z]+').stringMatch(value)!;
    if (_technical.contains(prefix)) continue;
    final digits = RegExp(r'[0-9]+$').stringMatch(value)!;
    yield (
      start: match.start,
      end: match.end,
      query: value.startsWith('FC2') ? 'FC2-PPV-$digits' : '$prefix-$digits',
    );
  }
}
