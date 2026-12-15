import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Installation credentials, independent of the website account and its token.
class JavdbDeviceAuth {
  JavdbDeviceAuth({
    required this.id,
    required this.secret,
    required this.clockOffsetSeconds,
  }) {
    if (!RegExp(r'^[A-Za-z0-9_.-]{16,128}$').hasMatch(id) ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(secret) ||
        clockOffsetSeconds.abs() > 315360000) {
      throw const FormatException('Invalid JavDB device credentials');
    }
  }

  final String id, secret;
  final int clockOffsetSeconds;

  String encode() => jsonEncode({
    'id': id,
    'secret': secret,
    'clockOffsetSeconds': clockOffsetSeconds,
  });

  factory JavdbDeviceAuth.decode(String value) {
    final data = jsonDecode(value) as Map<String, dynamic>;
    return JavdbDeviceAuth(
      id: data['id'] as String,
      secret: data['secret'] as String,
      clockOffsetSeconds: data['clockOffsetSeconds'] as int,
    );
  }

  @override
  String toString() => 'JavdbDeviceAuth(<redacted>)';
}

abstract interface class JavdbDeviceStore {
  Future<JavdbDeviceAuth?> read(String host);
  Future<void> write(String host, JavdbDeviceAuth value);
  Future<void> clear(String host);
}

/// V2 wire protocol verified against the official Android 1.9.44.21 client.
/// No account credentials are part of the bootstrap key or canonical message.
abstract final class JavdbV2Signing {
  static const version = '1.9.44';
  static const bootstrapKeyId = 'zgderkluz0';
  static const _bootstrapKey =
      'e1184d85e8e82e466ecc6d6932462eeae0ef6856f15288222234d107b1f812b6';
  static final _random = Random.secure();

  static String nonce() {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(24, (_) => alphabet[_random.nextInt(62)]).join();
  }

  static String canonical({
    required String method,
    required Uri uri,
    required String bodyHash,
    required int timestamp,
    required String nonce,
    required String identity,
  }) => [
    'JD2',
    method.toUpperCase(),
    uri.path,
    uri.query,
    bodyHash,
    '$timestamp',
    nonce,
    identity,
  ].join('\n');

  static String sign(String secret, String canonical) => Hmac(
    sha256,
    utf8.encode(secret),
  ).convert(utf8.encode(canonical)).toString();

  static Map<String, String> headers({
    required String method,
    required Uri uri,
    required String bodyHash,
    required int timestamp,
    required String nonce,
    JavdbDeviceAuth? device,
  }) {
    final identity = device?.id ?? bootstrapKeyId;
    return {
      device == null ? 'X-JD-Key' : 'X-JD-Device': identity,
      'X-JD-Ts': '$timestamp',
      'X-JD-Nonce': nonce,
      'X-JD-Sign': sign(
        device?.secret ?? _bootstrapKey,
        canonical(
          method: method,
          uri: uri,
          bodyHash: bodyHash,
          timestamp: timestamp,
          nonce: nonce,
          identity: identity,
        ),
      ),
    };
  }
}
