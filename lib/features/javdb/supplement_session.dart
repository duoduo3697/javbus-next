import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/platform_actions.dart';
import '../auth/session_store.dart';
import 'javdb_api.dart';
import 'javdb_client.dart';
import 'javdb_models.dart';
import 'javdb_session_store.dart';

/// Independent account lifecycle. Only verified sessions expose extra content.
class SupplementSession extends ChangeNotifier {
  SupplementSession({
    this.store = const SecureJavdbSessionStore(),
    JavdbClient Function(String device)? createClient,
  }) : _createClient =
           createClient ??
           ((id) => JavdbClient(
             deviceUuid: id,
             deviceStore: const SecureJavdbDeviceStore(),
             authDeviceInfo: _readAuthDeviceInfo,
           ));

  final SessionStore store;
  final JavdbClient Function(String) _createClient;
  JavdbClient? _client;
  JavdbApi? _api;
  JavdbSession? _saved;
  String? _userId, name, status;
  bool available = false, restoring = false, _disposed = false;
  int revision = 0;
  Future<void> _storage = Future.value();

  String? get owner => _userId == null ? null : 'javdb:user:$_userId';
  bool get canRestore => _saved != null;
  JavdbApi get api {
    if (_api == null) _install(JavdbClient.newDeviceUuid());
    return _api!;
  }

  void _install(String device) {
    _client?.close();
    _client = _createClient(device);
    _api = JavdbApi(_client!);
  }

  void _publish() {
    if (!_disposed) notifyListeners();
  }

  void _check(int ticket) {
    if (_disposed || ticket != revision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
  }

  Future<void> _persist(JavdbSession? value, int ticket) {
    final next = _storage.then((_) async {
      _check(ticket);
      if (value == null) {
        await store.clear();
      } else {
        await store.write(value.encode());
      }
    });
    _storage = next.catchError((Object _) {});
    return next;
  }

  Future<void> initialize() async {
    final ticket = ++revision;
    restoring = true;
    _publish();
    try {
      final raw = await store.read();
      _check(ticket);
      if (raw == null) return;
      _saved = JavdbSession.decode(raw);
      _install(_saved!.deviceUuid);
      _client!.replaceSession(_saved);
      await _verify(ticket);
    } on CatalogAccessFailure {
      // A newer logout or login owns the session now.
    } on Object {
      if (ticket == revision) status = '登录状态未能确认，请重试';
    } finally {
      if (!_disposed && ticket == revision) {
        restoring = false;
        _publish();
      }
    }
  }

  void _identity(Map<String, dynamic> data) {
    final user = javdbObject(data['user']);
    final id = user['id']?.toString();
    if (id == null || !RegExp(r'^[1-9][0-9]*$').hasMatch(id)) {
      throw const CatalogFailure('账号资料未能确认');
    }
    _userId = id;
    name = user['username'] as String? ?? user['name'] as String? ?? '已登录账号';
  }

  Future<void> _verify(int ticket) async {
    try {
      final data = await api.user();
      _check(ticket);
      _identity(data);
      available = true;
      status = null;
    } on JavdbAuthRequired {
      _check(ticket);
      available = false;
      status = '登录已失效，请重新登录';
      _client?.replaceSession(null);
    }
  }

  Future<void> verify() async {
    if (_saved == null || restoring) return;
    final ticket = revision;
    restoring = true;
    _client!.replaceSession(_saved);
    _publish();
    try {
      await _verify(ticket);
    } on Object {
      _check(ticket);
      status = '暂时无法确认登录状态，请重试';
      rethrow;
    } finally {
      if (!_disposed && ticket == revision) {
        restoring = false;
        _publish();
      }
    }
  }

  Future<JavdbCaptcha> captcha() => api.loginCaptcha();

  Future<void> login({
    required String username,
    required String password,
    required JavdbCaptcha challenge,
    required String answer,
  }) async {
    final ticket = ++revision;
    final session = await api.login(
      username: username,
      password: password,
      challenge: challenge,
      answer: answer,
    );
    try {
      _check(ticket);
      final user = await api.user();
      _check(ticket);
      _identity(user);
      await _persist(session, ticket);
      _check(ticket);
      _saved = session;
      available = true;
      status = null;
      _publish();
    } on Object {
      if (ticket == revision) {
        _client?.replaceSession(null);
        available = false;
        _publish();
      }
      rethrow;
    }
  }

  Future<T> read<T>(Future<T> Function(JavdbApi) request) async {
    if (!available) throw const CatalogAccessFailure('当前内容暂不可用');
    final ticket = revision;
    try {
      final result = await request(api);
      _check(ticket);
      return result;
    } on JavdbAuthRequired {
      _check(ticket);
      revision++;
      available = false;
      status = '登录已失效，请重新登录';
      _client?.replaceSession(null);
      _publish();
      throw const CatalogAccessFailure(
        '登录已失效，请重新登录',
        kind: CatalogFailureKind.login,
      );
    } on JavdbFailure catch (failure) {
      _check(ticket);
      if (failure.kind == JavdbFailureKind.timeout) {
        throw const CatalogNetworkFailure(
          '资料请求超时，请重试',
          kind: CatalogFailureKind.timeout,
        );
      }
      if (failure.kind == JavdbFailureKind.connection) {
        throw const CatalogNetworkFailure('资料加载失败，请重试');
      }
      if (failure.status == 429) {
        throw const CatalogFailure(
          '请求过于频繁，请稍后重试',
          kind: CatalogFailureKind.rateLimited,
        );
      }
      if (failure.status == 403) {
        throw const CatalogAccessFailure(
          '网站暂时拒绝访问',
          kind: CatalogFailureKind.denied,
        );
      }
      throw CatalogFailure(
        '资料暂时无法读取，请重试',
        kind: failure.kind == JavdbFailureKind.malformed
            ? CatalogFailureKind.malformed
            : CatalogFailureKind.unknown,
      );
    }
  }

  Future<void> logout() async {
    final ticket = ++revision;
    final wasAvailable = available;
    available = false;
    restoring = false;
    _client?.replaceSession(null);
    _publish();
    try {
      await _persist(null, ticket);
      _check(ticket);
    } on Object {
      if (ticket == revision && !_disposed) {
        available = wasAvailable;
        _client?.replaceSession(_saved);
        status = '退出未完成，请重试';
        _publish();
      }
      rethrow;
    }
    _saved = null;
    _userId = null;
    name = null;
    status = null;
    _publish();
  }

  @override
  void dispose() {
    _disposed = true;
    revision++;
    _client?.close();
    super.dispose();
  }
}

Future<Map<String, String>> _readAuthDeviceInfo() async {
  final info = await const PlatformActions().systemInfo();
  return {
    'device_name': 'JNext',
    'device_model': info['device'] ?? '',
    'system_version': info['system'] ?? '',
  };
}
