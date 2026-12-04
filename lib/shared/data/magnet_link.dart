/// Validate without rebuilding: copying/opening must preserve every parameter.
bool isMagnetLink(String value) {
  if (value.isEmpty || RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(value)) {
    return false;
  }
  try {
    final uri = Uri.parse(value);
    if (uri.scheme != 'magnet' ||
        uri.hasAuthority ||
        uri.path.isNotEmpty ||
        uri.hasFragment) {
      return false;
    }
    return (uri.queryParametersAll['xt'] ?? []).any(
      (xt) => RegExp(
        r'^urn:(?:btih:(?:[a-f0-9]{40}|[a-z2-7]{32})|btmh:1220[a-f0-9]{64})$',
        caseSensitive: false,
      ).hasMatch(xt),
    );
  } on FormatException {
    return false;
  }
}

final _magnetText = RegExp(
  r'''magnet:\?[^\s<>"'，。；！、）】》]+''',
  caseSensitive: false,
);

/// Keep original bytes for copying, including repeated trackers and encodings.
Iterable<({int start, int end, String link})> magnetRanges(String text) sync* {
  for (final match in _magnetText.allMatches(text)) {
    var value = match.group(0)!;
    while (!isMagnetLink(value) &&
        value.isNotEmpty &&
        '.,;!)]}'.contains(value[value.length - 1])) {
      value = value.substring(0, value.length - 1);
    }
    if (isMagnetLink(value)) {
      yield (start: match.start, end: match.start + value.length, link: value);
    }
  }
}
