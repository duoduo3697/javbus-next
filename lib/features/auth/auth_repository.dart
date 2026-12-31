import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../library/javbus_client.dart';
import 'auth_models.dart';
import 'javbus_auth_parser.dart';
import 'session_store.dart';

final authRepositoryProvider = Provider<AuthRepository?>((ref) => null);

class AuthRepository extends ChangeNotifier {
  AuthRepository({
    required this.store,
    JavbusClient? client,
    JavbusClient Function()? loginClient,
  }) : client = client ?? JavbusClient.forSession(),
       _loginClient = loginClient ?? (() => JavbusClient()) {
    this.client.onCookiesChanged = persist;
    this.client.onLoginRequired = expire;
  }
  final SessionStore store;
  final JavbusClient client;
  final JavbusClient Function() _loginClient;
  JavbusClient? _login;
  LoginChallenge? challenge;
  SiteUser? user;
  bool verified = false;
  String? status;
  int revision = 0;
  int? loginRevision;
  bool _disposed = false;
  Future<void> _writes = Future.value();
  (int, Digest)? _savedSession;
  Future<void>? _verification;
  Future<void> _serialize(Future<void> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.catchError((Object _) {});
    return result;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Digest _fingerprint(String raw) => sha256.convert(utf8.encode(raw));

  Future<void> _clearSession() {
    _savedSession = null;
    return store.clear();
  }

  /// Only local encrypted I/O before runApp; network verification runs separately.
  Future<void> initialize() async {
    final raw = await store.read();
    if (raw == null) return;
    try {
      final value = jsonDecode(raw) as Map<String, dynamic>;
      user = SiteUser.fromJson(Map<String, dynamic>.from(value['user'] as Map));
      client.replaceCookies(
        decodeCookies(Map<String, dynamic>.from(value['cookies'] as Map)),
        owner: user!.owner,
      );
      _savedSession = (revision, _fingerprint(raw));
      status = '会话待验证';
    } on Object {
      user = null;
      await _clearSession();
    }
  }

  Future<void> persist() {
    final ticket = revision;
    return _serialize(() async {
      if (ticket != revision || user == null || _disposed) return;
      // Expiry keeps the account name for re-login, but detaches the jar.
      if (!verified && client.accountOwner == null) return;
      final raw = encodeSession(user!.toJson(), client.cookies);
      final key = (ticket, _fingerprint(raw));
      if (_savedSession == key) return;
      // A failed platform write leaves the actual stored value uncertain.
      _savedSession = null;
      await store.write(raw);
      if (ticket == revision) _savedSession = key;
    });
  }

  Future<void> verify() {
    if (_verification != null) return _verification!;
    final request = _verify();
    _verification = request;
    return request.whenComplete(() {
      if (identical(_verification, request)) _verification = null;
    });
  }

  Future<void> _verify() async {
    if (user == null) return;
    final ticket = revision;
    try {
      final page = await client.get(
        Uri.parse('$javbusOrigin/forum/'),
        allowLogin: true,
      );
      if (ticket != revision) throw const CatalogFailure('账号状态已变化');
      final current = JavbusAuthParser.user(page);
      if (current == null || current.uid != user!.uid) {
        revision++;
        verified = false;
        status = '登录已失效，请重新登录';
        client.replaceCookies(DefaultCookieJar());
        await _serialize(_clearSession);
        _notify();
        throw const CatalogFailure('登录已失效，请重新登录');
      }
      user = current;
      verified = true;
      status =
          (await client.cookies.loadForRequest(Uri.parse('$javbusOrigin/')))
              .any((c) => c.name == 'bus_auth')
          ? null
          : '论坛已登录，影片库会话待恢复';
      await persist();
      _notify();
    } catch (error) {
      if (ticket == revision && !verified) {
        status = '会话未能验证，可重新登录';
        _notify();
      }
      rethrow;
    }
  }

  Future<LoginChallenge> beginLogin() async {
    if (verified) throw const CatalogFailure('请先退出当前账号');
    _login?.close();
    _login = _loginClient();
    challenge = null;
    final page = await _login!.get(
      Uri.parse('$javbusOrigin/forum/member.php?mod=logging&action=login'),
      allowLogin: true,
    );
    challenge = JavbusAuthParser.login(page);
    return refreshCaptcha();
  }

  Future<LoginChallenge> refreshCaptcha() async {
    final form = challenge;
    final transport = _login;
    if (form == null || transport == null) {
      throw const CatalogFailure('请先刷新登录表单');
    }
    if (form.captchaScript == null) return form;
    final script = await transport.get(
      form.captchaScript!.replace(
        queryParameters: {
          ...form.captchaScript!.queryParameters,
          '_': DateTime.now().microsecondsSinceEpoch.toString(),
        },
      ),
      referer: form.page,
      allowLogin: true,
    );
    final image = await transport.image(
      JavbusAuthParser.captchaImage(script),
      referer: form.page,
    );
    if (!identical(_login, transport)) throw const CatalogFailure('登录表单已变化');
    return challenge = form.withImage(image);
  }

  void cancelLogin() {
    _login?.close();
    _login = null;
    challenge = null;
  }

  Future<void> login({
    required String username,
    required String password,
    required String captcha,
    String question = '0',
    String answer = '',
  }) async {
    if (verified) throw const CatalogFailure('请先退出当前账号');
    final transport = _login;
    final form = challenge;
    if (transport == null || form == null) {
      throw const CatalogFailure('登录表单已失效，请刷新');
    }
    final ticket = revision;
    final response = await transport.post(
      form.action.replace(
        queryParameters: {...form.action.queryParameters, 'inajax': '1'},
      ),
      {
        ...form.fields,
        'loginfield': 'username',
        'username': username.trim(),
        'password': password,
        'questionid': question,
        'answer': answer,
        'seccodeverify': captcha.trim(),
        'cookietime': '2592000',
        'loginsubmit': 'true',
      },
      referer: form.page,
      allowLogin: true,
    );
    final identity = JavbusAuthParser.user(
      await transport.get(Uri.parse('$javbusOrigin/forum/'), allowLogin: true),
    );
    if (identity == null) {
      throw CatalogFailure(JavbusAuthParser.loginFailure(response));
    }
    if (!identical(_login, transport) ||
        ticket != revision ||
        (user != null && identity.uid != user!.uid)) {
      throw const CatalogFailure('请先退出当前账号，再登录其他账号');
    }
    String? catalogWarning;
    try {
      await _catalogSession(transport, initial: response);
    } catch (_) {
      catalogWarning = '论坛已登录，影片库会话待恢复';
    }
    // Write encrypted credentials first: failed persistence is not successful login.
    await _serialize(() async {
      if (ticket != revision || !identical(_login, transport)) {
        throw const CatalogFailure('登录已取消，请重试');
      }
      final raw = encodeSession(identity.toJson(), transport.cookies);
      _savedSession = null;
      await store.write(raw);
      if (ticket != revision || !identical(_login, transport)) {
        // A cancellation during native I/O must not survive the next launch.
        // Subsequent login/logout storage operations remain queued after this.
        await _clearSession();
        throw const CatalogFailure('登录已取消，请重试');
      }
      revision++;
      _savedSession = (revision, _fingerprint(raw));
      user = identity;
      loginRevision = revision;
      verified = true;
      status = catalogWarning;
      client.replaceCookies(transport.cookies, owner: identity.owner);
      _login = null;
      challenge = null;
      transport.close();
      _notify();
    });
  }

  Future<void> requireForumSession({bool fresh = false}) async {
    final ticket = revision;
    if (user == null) throw const CatalogFailure('请先登录网站账号');
    if (!verified || fresh) await verify();
    if (!verified) throw const CatalogFailure('请重新登录后操作');
    check(ticket);
  }

  Future<void> requireSession({bool fresh = false}) async {
    final ticket = revision;
    await requireForumSession(fresh: fresh);
    check(ticket);
    await _catalogSession(client);
    check(ticket);
    if (status == '论坛已登录，影片库会话待恢复') {
      status = null;
      _notify();
    }
  }

  Future<void> _catalogSession(
    JavbusClient transport, {
    JavbusPage? initial,
  }) async {
    Future<bool> present() async =>
        (await transport.cookies.loadForRequest(Uri.parse('$javbusOrigin/')))
            .any((c) => c.name == 'bus_auth');
    if (await present()) return;
    var page = initial;
    var callbacks = page == null
        ? <Uri>[]
        : JavbusAuthParser.catalogCallbacks(page);
    if (callbacks.isEmpty) {
      page = await transport.get(
        Uri.parse('$javbusOrigin/forum/member.php?mod=logging&action=login'),
        allowLogin: true,
      );
      callbacks = JavbusAuthParser.catalogCallbacks(page);
    }
    for (final uri in callbacks) {
      await transport.get(uri, referer: page!.uri, allowLogin: true);
      if (await present()) return;
    }
    throw const CatalogFailure('影片库会话尚未确认，请稍后重试');
  }

  void check(int ticket) {
    if (ticket != revision || !verified || user == null) {
      throw const CatalogFailure('账号状态已变化，请重试');
    }
  }

  Future<void> expire() async {
    if (user == null) return;
    revision++;
    verified = false;
    status = '登录已失效，请重新登录';
    client.replaceCookies(DefaultCookieJar());
    try {
      await _serialize(_clearSession);
    } finally {
      _notify();
    }
  }

  Future<String?> logout() async {
    final oldUser = user;
    final remote = _loginClient();
    remote.replaceCookies(
      decodeCookies(
        jsonDecode(jsonEncode(encodeCookies(client.cookies)))
            as Map<String, dynamic>,
      ),
    );
    revision++;
    verified = false;
    cancelLogin();
    client.replaceCookies(DefaultCookieJar());
    try {
      await _serialize(_clearSession);
    } catch (_) {
      status = '本机会话清除失败，请重试退出';
      _notify();
      remote.close();
      rethrow;
    }
    user = null;
    status = null;
    _notify();
    try {
      // The catalog and forum have separate cookies. Use the catalog's actual
      // logout link first, then obtain the forum's current formhash.
      try {
        final home = await remote.get(
          Uri.parse('$javbusOrigin/'),
          allowLogin: true,
        );
        final exits = home.document
            .querySelectorAll('a[href]')
            .map((a) => home.uri.resolve(a.attributes['href']!))
            .where(
              (u) =>
                  JavbusClient.isSiteUri(u) &&
                  u.path == '/member.php' &&
                  u.queryParameters['mdl'] == 'logout',
            );
        if (exits.isNotEmpty) {
          await remote.get(exits.first, referer: home.uri, allowLogin: true);
        }
      } catch (_) {
        // A logout response may be unreadable after its cookies were cleared.
        // Still attempt the forum logout and verify both sessions below.
      }
      final current = JavbusAuthParser.user(
        await remote.get(Uri.parse('$javbusOrigin/forum/'), allowLogin: true),
      );
      if (current != null && oldUser != null && current.uid != oldUser.uid) {
        return '已退出本机，网站退出状态未能确认';
      }
      if (current?.logout != null) {
        final response = await remote.get(current!.logout!, allowLogin: true);
        for (final uri in JavbusAuthParser.catalogCallbacks(response)) {
          try {
            await remote.get(uri, referer: response.uri, allowLogin: true);
          } catch (_) {
            // Final state checks, rather than a callback status, decide success.
          }
        }
      }
      final remaining = JavbusAuthParser.user(
        await remote.get(Uri.parse('$javbusOrigin/forum/'), allowLogin: true),
      );
      final catalogCookie = (await remote.cookies.loadForRequest(
        Uri.parse('$javbusOrigin/'),
      )).any((c) => c.name == 'bus_auth');
      return remaining == null && !catalogCookie ? null : '已退出本机，网站退出状态未能确认';
    } catch (_) {
      return '已退出本机，网站退出请求未能确认';
    } finally {
      remote.close();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    revision++;
    cancelLogin();
    client.close();
    super.dispose();
  }
}
