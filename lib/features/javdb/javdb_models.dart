import 'dart:convert';
import 'dart:typed_data';

enum JavdbZone { censored, uncensored, western, fc2, anime }

enum JavdbEntity { actor, series, maker, director, code }

/// Collection identity is independent of the filmography's browsing zone.
String javdbActorCollectionId(String id) {
  final parts = id.split(':');
  if (parts.length < 3 ||
      parts.length > 4 ||
      parts[0] != 'javdb' ||
      parts[1] != 'actress') {
    throw ArgumentError('Invalid actor identity');
  }
  return 'javdb:actress:${javdbResourceId(parts[2])}:0';
}

enum JavdbPeriod { daily, weekly, monthly }

enum JavdbWatchStatus { wantWatch, watched }

enum JavdbFailureKind { unknown, connection, timeout, malformed }

class JavdbFailure implements Exception {
  const JavdbFailure(
    this.message, {
    this.action,
    this.status,
    this.kind = JavdbFailureKind.unknown,
  });
  final JavdbFailureKind kind;
  final String message;
  final String? action;
  final int? status;
  @override
  String toString() => message;
}

class JavdbAuthRequired extends JavdbFailure {
  const JavdbAuthRequired({super.action, super.status})
    : super('JavDB 登录已失效，请重新登录');
}

class JavdbSession {
  JavdbSession({required this.token, required this.deviceUuid}) {
    if (token.isEmpty || RegExp(r'\s').hasMatch(token)) {
      throw const FormatException('Invalid JavDB token');
    }
    if (!RegExp(r'^[A-Za-z0-9-]{16,64}$').hasMatch(deviceUuid)) {
      throw const FormatException('Invalid JavDB device');
    }
  }
  final String token, deviceUuid;
  String encode() => jsonEncode({'token': token, 'deviceUuid': deviceUuid});
  factory JavdbSession.decode(String value) {
    final json = jsonDecode(value) as Map<String, dynamic>;
    return JavdbSession(
      token: json['token'] as String,
      deviceUuid: json['deviceUuid'] as String,
    );
  }
  @override
  String toString() => 'JavdbSession(<redacted>)';
}

class JavdbCaptcha {
  const JavdbCaptcha({
    required this.key,
    required this.image,
    required this.expiresAt,
    required this.host,
    required this.deviceUuid,
    required this.revision,
  });
  final String key, deviceUuid;
  final Uint8List image;
  final DateTime expiresAt;
  final Uri host;
  final int revision;
  @override
  String toString() => 'JavdbCaptcha(<redacted>)';
}

String javdbResourceId(String id) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) {
    throw ArgumentError('Invalid JavDB resource ID');
  }
  return id;
}

Map<String, dynamic> javdbObject(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const JavdbFailure(
      'JavDB 返回的数据格式异常',
      kind: JavdbFailureKind.malformed,
    );
  }
  return value;
}

List<Map<String, dynamic>> javdbItems(Map<String, dynamic> data, String key) {
  final value = data[key];
  if (value is! List) {
    throw const JavdbFailure(
      'JavDB 返回的列表格式异常',
      kind: JavdbFailureKind.malformed,
    );
  }
  // Upstream comment arrays can contain null placeholders.
  return [
    for (final item in value)
      if (item != null) javdbObject(item),
  ];
}

String normalizeJavdbNumber(String value) {
  final text = value.trim();
  final match = RegExp(
    r'^FC2[-_\s]*(?:PPV[-_\s]*)?(\d+)$',
    caseSensitive: false,
  ).firstMatch(text);
  return match == null ? text : 'FC2-${match[1]}';
}

String javdbMagnet(Map<String, dynamic> value) {
  final hash = value['hash'];
  if (hash is! String ||
      !RegExp(r'^(?:[a-fA-F0-9]{40}|[A-Za-z2-7]{32})$').hasMatch(hash)) {
    throw const JavdbFailure('JavDB 返回的磁力标识无效');
  }
  return 'magnet:?xt=urn:btih:$hash';
}
