import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../shared/data/site_cookie_jar.dart';

abstract interface class SessionStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureSessionStore implements SessionStore {
  const SecureSessionStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'javbus.session.v1';
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

// Preserve scope, secure/HttpOnly attributes, expiry and original max-age clock.
Map<String, dynamic> encodeCookies(DefaultCookieJar jar) => {
  'host': jar.hostCookies,
  'domain': jar.domainCookies,
};

DefaultCookieJar decodeCookies(Map<String, dynamic> value) {
  final jar = SiteCookieJar();
  for (final kind in ['host', 'domain']) {
    final target = kind == 'host' ? jar.hostCookies : jar.domainCookies;
    for (final domain in (value[kind] as Map).entries) {
      if (![
        'www.javbus.com',
        'javbus.com',
        '.javbus.com',
      ].contains(domain.key)) {
        continue;
      }
      target[domain.key as String] = {
        for (final path in (domain.value as Map).entries)
          path.key as String: {
            for (final cookie in (path.value as Map).entries)
              cookie.key as String: SerializableCookie.fromJson(
                cookie.value as String,
              ),
          },
      };
    }
  }
  return jar;
}

String encodeSession(Map<String, dynamic> user, DefaultCookieJar jar) =>
    jsonEncode({'user': user, 'cookies': encodeCookies(jar)});
