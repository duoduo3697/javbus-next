import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../auth/session_store.dart';
import 'javdb_models.dart';
import 'javdb_device_auth.dart';

/// Stores only JavdbSession.encode(); passwords and captchas are never persisted.
class SecureJavdbSessionStore implements SessionStore {
  const SecureJavdbSessionStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'javdb.session.v1';
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) =>
      _storage.write(key: _key, value: JavdbSession.decode(value).encode());
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// Device secrets use a separate secure-storage namespace from account tokens.
class SecureJavdbDeviceStore implements JavdbDeviceStore {
  const SecureJavdbDeviceStore();
  static const _storage = FlutterSecureStorage();
  String _key(String host) {
    if (!const {'apidd.spthgb.com', 'apidd.czssdgz.com'}.contains(host)) {
      throw ArgumentError('Untrusted JavDB device store host');
    }
    return 'javdb.device.v2.$host';
  }

  @override
  Future<JavdbDeviceAuth?> read(String host) async {
    final value = await _storage.read(key: _key(host));
    if (value == null) return null;
    try {
      return JavdbDeviceAuth.decode(value);
    } on Object {
      // A damaged device record cannot invalidate or delete an account token.
      await clear(host);
      return null;
    }
  }

  @override
  Future<void> write(String host, JavdbDeviceAuth value) =>
      _storage.write(key: _key(host), value: value.encode());
  @override
  Future<void> clear(String host) => _storage.delete(key: _key(host));
}
