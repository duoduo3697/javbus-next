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

/// Canonical identity only. Keep the original URI for copying and opening.
String? magnetIdentity(String value) {
  if (!isMagnetLink(value)) return null;
  final keys = <String>{};
  for (final xt in Uri.parse(value).queryParametersAll['xt'] ?? <String>[]) {
    final clean = xt.toLowerCase();
    if (clean.startsWith('urn:btih:')) {
      final hash = clean.substring(9);
      if (RegExp(r'^[a-f0-9]{40}$').hasMatch(hash)) {
        keys.add('btih:$hash');
      } else if (RegExp(r'^[a-z2-7]{32}$').hasMatch(hash)) {
        const alphabet = 'abcdefghijklmnopqrstuvwxyz234567';
        var bits = 0, buffer = 0;
        final bytes = <int>[];
        for (final character in hash.codeUnits) {
          buffer =
              (buffer << 5) | alphabet.indexOf(String.fromCharCode(character));
          bits += 5;
          if (bits >= 8) {
            bits -= 8;
            bytes.add((buffer >> bits) & 255);
            buffer &= (1 << bits) - 1;
          }
        }
        keys.add(
          'btih:${bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}',
        );
      }
    } else if (RegExp(r'^urn:btmh:1220[a-f0-9]{64}$').hasMatch(clean)) {
      keys.add(clean.substring(4));
    }
  }
  // Conflicting identities are never guessed or collapsed into one torrent.
  final v1 = keys.where((key) => key.startsWith('btih:')).toList();
  if (v1.length == 1) return v1.single;
  if (v1.isEmpty && keys.length == 1) return keys.single;
  return null;
}
