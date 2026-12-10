import 'dart:convert';

import 'magnet_link.dart';

final _unsafe = RegExp(r'[\s\x00-\x1f\x7f]');
final _ed2k = RegExp(
  r'^ed2k://\|file\|[^|?#]+\|[0-9]+\|[a-f0-9]{32}\|(?:h=[a-z2-7]{32}\|)?/(?:\|sources,[^|?#]+\|/)?$',
  caseSensitive: false,
);

bool isEd2kLink(String value) =>
    !_unsafe.hasMatch(value) && _ed2k.hasMatch(value);

bool isThunderLink(String value) {
  if (value.length > 65536 || _unsafe.hasMatch(value)) return false;
  final match = RegExp(
    r'^thunder://([a-z0-9+/_=-]+)$',
    caseSensitive: false,
  ).firstMatch(value);
  if (match == null) return false;
  try {
    final decoded = utf8.decode(base64.decode(base64.normalize(match[1]!)));
    if (!decoded.startsWith('AA') || !decoded.endsWith('ZZ')) return false;
    final target = decoded.substring(2, decoded.length - 2);
    if (_unsafe.hasMatch(target)) return false;
    final uri = Uri.parse(target);
    return {'http', 'https', 'ftp'}.contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        !uri.hasFragment;
  } on FormatException {
    return false;
  }
}

bool isDownloadLink(String value) =>
    isMagnetLink(value) || isEd2kLink(value) || isThunderLink(value);

final _downloadText = RegExp(
  r'''(?:ed2k|thunder)://[^\s<>"'，。；！、）】》]+''',
  caseSensitive: false,
);

/// Original bytes survive validation, copying and dispatch to another app.
Iterable<({int start, int end, String link})> downloadLinkRanges(String text) {
  final found = magnetRanges(text).toList();
  for (final match in _downloadText.allMatches(text)) {
    var end = match.end;
    while (end > match.start && '.,;!)]}'.contains(text[end - 1])) {
      end--;
    }
    final value = text.substring(match.start, end);
    if (isDownloadLink(value)) {
      found.add((
        start: match.start,
        end: match.start + value.length,
        link: value,
      ));
    }
  }
  return found..sort((a, b) => a.start.compareTo(b.start));
}

final _btHash = RegExp(
  r'^(?:[a-f0-9]{40}|[a-z2-7]{32})$',
  caseSensitive: false,
);
String? btHashValue(String text) {
  final value = text.trim();
  return _btHash.hasMatch(value) ? value : null;
}

final _hashText = RegExp(
  r'\b(?:[a-f0-9]{40}|[a-z2-7]{32})\b',
  caseSensitive: false,
);
final _btContext = RegExp(
  r'info\s*hash|bt\s*(?:种子)?\s*(?:hash|哈希)|磁力(?:链接|链)?\s*(?:hash|哈希|特征码)',
  caseSensitive: false,
);
final _fileContext = RegExp(
  r'115|sha[ -]?1|md5|校验|checksum|文件\s*(?:hash|哈希)',
  caseSensitive: false,
);
final _url = RegExp(
  r'''(?:[a-z][a-z0-9+.-]*://|magnet:\?)[^\s<>"']+''',
  caseSensitive: false,
);

/// A nearby BT label proposes a candidate; it never establishes an info hash.
Iterable<String> btHashCandidates(String text) sync* {
  final urls = _url.allMatches(text).toList();
  for (final match in _hashText.allMatches(text)) {
    if (urls.any((u) => match.start >= u.start && match.start < u.end)) {
      continue;
    }
    final start = (match.start - 64).clamp(0, text.length);
    final end = (match.end + 64).clamp(0, text.length);
    final context = text.substring(start, end);
    if (_btContext.hasMatch(context) && !_fileContext.hasMatch(context)) {
      yield match[0]!;
    }
  }
}
