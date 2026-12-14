import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../auth/session_store.dart';
import 'javdb_models.dart';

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
