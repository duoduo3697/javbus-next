import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/javbus_auth_parser.dart';
import 'package:jnext/features/auth/session_store.dart';
import 'package:jnext/features/auth/site_favorites.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/data/site_cookie_jar.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'javbus_test.dart' show fixture, page, body, client, FixtureAdapter;
import 'support.dart';

// Observe the actual Dio adapter configuration without opening a socket.
class _OfflineClient implements HttpClient {
  @override
  Duration idleTimeout = Duration.zero;
  @override
  Duration? connectionTimeout;
  int attempts = 0;
  bool closed = false;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    attempts++;
    throw const SocketException('offline');
  }

  @override
  void close({bool force = false}) => closed = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class DelayedAdapter implements HttpClientAdapter {
  final response = Completer<ResponseBody>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => response.future;
  @override
  void close({bool force = false}) {}
}

class MemorySession implements SessionStore {
  String? value;
  int writes = 0;
  bool fail = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String raw) async {
    writes++;
    if (fail) throw StateError('secure storage unavailable');
    value = raw;
  }

  @override
  Future<void> clear() async {
    if (fail) throw StateError('secure storage unavailable');
    value = null;
  }
}

class DelayedSession extends MemorySession {
  final started = Completer<void>(), release = Completer<void>();
  @override
  Future<void> write(String raw) async {
    started.complete();
    await release.future;
    await super.write(raw);
  }
}

String userPage(String uid) =>
    '<div id="um"><strong class="vwmy"><a href="home.php?mod=space&uid=$uid">虚构用户$uid</a></strong><a id="g_upmine">虚构用户组</a><a href="member.php?mod=logging&action=logout&formhash=fixture">退出</a></div>';
const guestPage = '<form id="lsform"><input name="username"></form>';
String catalogCallback({bool logout = false}) =>
    '<script src="https://www.javbus.com/api/uc.php?time=fixture&code=${logout ? 'logout' : 'login'}"></script>';
String moviePage({bool selected = false, bool actress = false}) =>
    fixture('detail').replaceFirst(
      '<div class="info">',
      '''<input id="token" value="fixture-token"><div class="info">
<p><span class="mypointer" value="movie-opaque" title="${selected ? '取消收藏' : '收藏'}"><i class="glyphicon ${selected ? 'glyphicon-heart' : 'glyphicon-heart-empty'}"></i></span></p>
<p><a href="/studio/demo">虚构工作室</a><span class="mypointer" value="studio-opaque" title="收藏"></span></p>
<ul><li><div class="star-name"><a href="/star/alpha">林间</a></div><span class="starfav"><span class="mypointer" value="actress-opaque" title="${actress ? '取消收藏' : '收藏'}"></span></span></li></ul>''',
    );
String favoritesPage(String id, {bool next = false}) =>
    '<div id="waterfall"><a class="movie-box" href="/$id"><img title="虚构收藏 $id"><div class="photo-info"><span>虚构收藏</span><date>$id</date></div></a></div>${next ? '<ul class="pagination"><li><a id="next" href="/member/&mdl=favor&mod=ce&sort=0&page=2">下一页</a></li></ul>' : ''}';

class FakeSite {
  String uid = '42';
  bool expired = false,
      rejectLogin = false,
      selected = false,
      actress = false,
      failAfterWrite = false,
      failBeforeWrite = false,
      failSecond = false;
  int posts = 0;
  final adapters = <FixtureAdapter>[];
  bool signed(RequestOptions r) =>
      !expired &&
      (r.headers['cookie'] as String? ?? '').contains('session=fake-$uid');
  JavbusClient transport() {
    final a = FixtureAdapter(respond);
    adapters.add(a);
    return client(a);
  }

  Iterable<RequestOptions> get calls => adapters.expand((a) => a.calls);
  ResponseBody respond(RequestOptions r) {
    final u = r.uri;
    if (u.path == '/forum/member.php') {
      if (u.queryParameters['action'] == 'logout') {
        expired = true;
        return body(
          '$guestPage${catalogCallback(logout: true)}',
          headers: {
            'set-cookie': ['session=; Max-Age=0; Path=/; Secure; HttpOnly'],
          },
        );
      }
      if (r.method == 'POST') {
        if (rejectLogin) return body('<root><![CDATA[密碼錯誤]]></root>');
        return body(
          '<root><![CDATA[欢迎${catalogCallback()}]]></root>',
          headers: {
            'set-cookie': [
              'session=fake-$uid; Path=/; Secure; HttpOnly; Max-Age=2592000',
            ],
          },
        );
      }
      return body(signed(r) ? catalogCallback() : fixture('auth-login'));
    }
    if (u.path == '/api/uc.php') {
      return body(
        '',
        headers: {
          'set-cookie': [
            u.queryParameters['code'] == 'logout'
                ? 'bus_auth=; Max-Age=0; Path=/; Secure; HttpOnly'
                : 'bus_auth=fixture-bus; Max-Age=2592000; Path=/; Secure; HttpOnly',
          ],
        },
      );
    }
    if (u.path == '/forum/misc.php') {
      if (u.queryParameters['action'] == 'update') {
        return body(
          '''var image='<img src="misc.php?mod=seccode&update=fixture&idhash=fixturecode">';''',
        );
      }
      return ResponseBody.fromBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZlG8AAAAASUVORK5CYII=',
        ),
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }
    if (u.path == '/forum/') return body(signed(r) ? userPage(uid) : guestPage);
    if (u.path == '/') {
      return body(
        signed(r)
            ? '<a href="/member/&mdl=favor&mod=ce&sort=0">影片收藏</a><a href="/member/&mdl=favor&sort=4">演员收藏</a><a href="/member.php?mdl=logout">退出</a>'
            : guestPage,
      );
    }
    if (u.path == '/member.php' && u.queryParameters['mdl'] == 'logout') {
      return body(
        '',
        headers: {
          'set-cookie': ['bus_auth=; Max-Age=0; Path=/; Secure; HttpOnly'],
        },
      );
    }
    if (u.path == '/DEMO-001') {
      return body(moviePage(selected: selected, actress: actress));
    }
    if (u.path == '/star/alpha') return body(fixture('actress'));
    if (u.path.startsWith('/member/')) {
      if (!signed(r)) return body('<form id="loginform_expired"></form>');
      if (u.path.contains('sort=4')) {
        return body(
          '<div id="waterfall"><a class="avatar-box" href="/star/alpha"><div class="photo-info"><span>林间</span></div></a></div>',
        );
      }
      if (u.path.contains('page=2')) {
        return failSecond
            ? body('unavailable', status: 503)
            : body(favoritesPage('DEMO-002'));
      }
      return body(favoritesPage('DEMO-001', next: true));
    }
    if (u.path == '/ajax/addfavorite.php') {
      posts++;
      if (!signed(r) || failBeforeWrite) {
        return body('unavailable', status: 503);
      }
      if (u.queryParameters['code'] == 'movie-opaque') {
        selected = !selected;
      } else if (u.queryParameters['code'] == 'actress-opaque') {
        actress = !actress;
      } else {
        throw StateError('Unknown opaque code');
      }
      if (failAfterWrite) return body('unavailable', status: 503);
      final state = u.queryParameters['code'] == 'movie-opaque'
          ? selected
          : actress;
      return body(
        jsonEncode({
          'act': '<i class="glyphicon glyphicon-heart"></i>',
          'title': state ? '取消收藏' : '收藏',
          'code': 'new-opaque',
          'token': 'new-token',
        }),
      );
    }
    return body('missing', status: 404);
  }
}

class ActorFallbackSite extends FakeSite {
  bool missingAll = false;
  bool onlyUnrelatedWorks = false;
  ResponseBody? searchResponse;
  ResponseBody? firstFilmResponse;
  @override
  ResponseBody respond(RequestOptions r) {
    if (r.uri.path == '/actresses') return body(fixture('actresses'));
    if (r.uri.path == '/star/alpha') {
      if (onlyUnrelatedWorks) {
        return body(fixture('actress').replaceAll('DEMO-001', 'DEMO-002'));
      }
      return body(
        fixture('actress')
            .replaceAll('DEMO-001', 'SWAP')
            .replaceAll('DEMO-002', 'DEMO-001')
            .replaceAll('SWAP', 'DEMO-002'),
      );
    }
    if (r.uri.path.startsWith('/search/')) {
      return searchResponse ??
          body(fixture('list').replaceAll('/page/7', '/search/fixture/7'));
    }
    if (r.uri.path.toUpperCase() == '/DEMO-002' && firstFilmResponse != null) {
      return firstFilmResponse!;
    }
    if (r.uri.path.toUpperCase() == '/DEMO-002' ||
        (missingAll && r.uri.path == '/DEMO-001')) {
      return body(moviePage().replaceAll('/star/alpha', '/star/unrelated'));
    }
    return super.respond(r);
  }
}

Future<AuthRepository> authenticated(FakeSite site, MemorySession vault) async {
  final auth = AuthRepository(
    store: vault,
    client: site.transport(),
    loginClient: site.transport,
  );
  await auth.beginLogin();
  await auth.login(
    username: '虚构用户',
    password: 'fixture-password',
    captcha: 'DEMO',
  );
  return auth;
}

Future<ProviderContainer> containerFor(
  AuthRepository auth,
  MemoryStore store,
) async {
  final repo = JavbusCatalogRepository(store, client: auth.client);
  final c = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      localStoreProvider.overrideWithValue(store),
      catalogProvider.overrideWithValue(repo),
    ],
  );
  c.listen(favoritesProvider, (_, _) {});
  await c.read(profileProvider.future);
  await c.read(favoritesProvider.future);
  return c;
}

void main() {
  test('only the main transport extends idle reuse and failed reads are not replayed', () async {
    final clients = <_OfflineClient>[];
    await HttpOverrides.runZoned(
      () async {
        final auth = AuthRepository(store: MemorySession());
        final public = JavbusClient();
        try {
          for (final transport in [auth.client, public, auth.client]) {
            await expectLater(
              transport.get(Uri.parse('$javbusOrigin/')),
              throwsA(isA<CatalogNetworkFailure>()),
            );
          }
          expect(clients.map((c) => c.attempts), [2, 1]);
          expect(clients.first.idleTimeout, const Duration(seconds: 12));
          expect(clients.last.idleTimeout, const Duration(seconds: 3));
          expect(clients.first.connectionTimeout, const Duration(seconds: 12));
        } finally {
          auth.dispose();
          public.close();
        }
      },
      createHttpClient: (_) {
        final client = _OfflineClient();
        clients.add(client);
        return client;
      },
    );
    expect(clients.every((c) => c.closed), isTrue);
  });

  test(
    'unchanged verification, pages and same-site media reuse one secure write',
    () async {
      final site = FakeSite(), vault = MemorySession();
      final auth = await authenticated(site, vault);
      addTearDown(auth.dispose);
      final home = Uri.parse('$javbusOrigin/forum/');
      await auth.verify();
      await Future.wait([
        for (var i = 0; i < 12; i++) ...[
          auth.client.get(home),
          auth.client.media(home.resolve('misc.php'), referer: home),
        ],
      ]);
      expect(vault.writes, 1);
      await auth.logout();
      expect(vault.value, isNull);
      site.expired = false;
      site.uid = '43';
      await auth.beginLogin();
      await auth.login(
        username: 'fixture',
        password: 'fixture',
        captcha: 'fixture',
      );
      await auth.verify();
      expect(vault.writes, 2);
      expect(vault.value, contains('fake-43'));
      expect(vault.value, isNot(contains('fake-42')));
    },
  );

  test(
    'redirect, media renewal, deletion and identity changes still persist',
    () async {
      final vault = MemorySession();
      final initial = await authenticated(FakeSite(), vault);
      initial.dispose();
      final home = Uri.parse('$javbusOrigin/forum/');
      final adapter = FixtureAdapter((r) {
        if (r.uri.path == '/redirect') {
          return body(
            '',
            status: 302,
            headers: {
              'location': ['/'],
              'set-cookie': ['extra=fake; Path=/; Secure; Max-Age=60'],
            },
          );
        }
        if (r.uri.path == '/renew') {
          return ResponseBody.fromBytes(
            [1],
            200,
            headers: {
              'content-type': ['image/png'],
              'set-cookie': ['extra=fake; Path=/; Secure; Max-Age=120'],
            },
          );
        }
        if (r.uri.path == '/delete') {
          return body(
            '',
            headers: {
              'set-cookie': ['extra=; Path=/; Max-Age=0'],
            },
          );
        }
        return body(userPage('42').replaceAll('虚构用户42', '新名称'));
      });
      final auth = AuthRepository(store: vault, client: client(adapter));
      addTearDown(auth.dispose);
      await auth.initialize();
      await auth.client.get(home.resolve('/redirect'));
      expect(adapter.calls.last.headers['cookie'], contains('extra=fake'));
      expect(vault.writes, 2);
      await auth.client.media(home.resolve('/renew'), referer: home);
      expect(vault.writes, 3);
      expect(vault.value, contains('Max-Age=120'));
      await auth.client.get(home.resolve('/delete'));
      expect(vault.writes, 4);
      expect(vault.value, isNot(contains('extra=fake')));
      await auth.verify();
      expect(vault.writes, 5);
      expect(vault.value, contains('新名称'));
    },
  );

  test(
    'failed persistence retries unchanged bytes once and expires in order',
    () async {
      final vault = MemorySession();
      final auth = await authenticated(FakeSite(), vault);
      addTearDown(auth.dispose);
      final home = Uri.parse('$javbusOrigin/forum/');
      await auth.client.cookies.saveFromResponse(home, [
        Cookie.fromSetCookieValue('renewed=fake; Path=/; Max-Age=60'),
      ]);
      vault.fail = true;
      await expectLater(auth.persist(), throwsStateError);
      expect(vault.value, isNot(contains('renewed=fake')));
      vault.fail = false;
      await Future.wait([
        auth.persist(),
        auth.persist(),
        auth.client.get(home),
      ]);
      expect(vault.writes, 3);
      expect(vault.value, contains('renewed=fake'));
      final pending = auth.persist();
      await auth.expire();
      await pending;
      await auth.persist();
      expect(vault.value, isNull);
    },
  );

  test(
    'cancelling login during secure storage cannot leave a restorable session',
    () async {
      final site = FakeSite(), vault = DelayedSession();
      final auth = AuthRepository(
        store: vault,
        client: site.transport(),
        loginClient: site.transport,
      );
      addTearDown(auth.dispose);
      await auth.beginLogin();
      final login = auth.login(
        username: 'fixture',
        password: 'fixture',
        captcha: 'fixture',
      );
      final failure = expectLater(login, throwsA(isA<CatalogFailure>()));
      await vault.started.future;
      auth.cancelLogin();
      vault.release.complete();
      await failure;
      expect(vault.value, isNull);
      expect(auth.user, isNull);
      expect(auth.verified, isFalse);
    },
  );
  test('catalog bridge follows only fixed same-site root callbacks, preserving opaque parameters', () {
    final callbacks = JavbusAuthParser.catalogCallbacks(
      page('''
<script src="http://www.javbus.com/api/uc.php?time=fixture&amp;code=a%2Bb%3D"></script>
<script src="https://external.test/api/uc.php?time=fixture&code=fixture"></script>
<script src="/forum/api/uc.php?time=fixture&code=fixture"></script>
<script src="/api/uc.php?code=missing-time"></script>
''', path: '/forum/member.php'),
    );
    expect(callbacks, hasLength(1));
    expect(callbacks.single.scheme, 'https');
    expect(callbacks.single.path, '/api/uc.php');
    expect(callbacks.single.queryParameters['code'], 'a+b=');
    expect(
      JavbusAuthParser.catalogCallbacks(
        page(
          List.generate(
            12,
            (i) =>
                '<script src="/api/uc.php?time=fixture&code=fixture$i"></script>',
          ).join(),
        ),
      ).length,
      12,
    );
  });
  test('catalog session can recover from a verified forum session without credentials', () async {
    final site = FakeSite(), vault = MemorySession();
    final auth = await authenticated(site, vault);
    addTearDown(auth.dispose);
    await auth.client.cookies.saveFromResponse(Uri.parse('$javbusOrigin/'), [
      Cookie.fromSetCookieValue('bus_auth=; Max-Age=0; Path=/; Secure'),
    ]);
    final previousPosts = site.calls.where((r) => r.method == 'POST').length;
    final before = site.calls.length;
    await auth.requireForumSession();
    expect(site.calls.length, before);
    await auth.requireSession();
    expect(
      (await auth.client.cookies.loadForRequest(Uri.parse('$javbusOrigin/')))
          .any((c) => c.name == 'bus_auth'),
      isTrue,
    );
    expect(site.calls.where((r) => r.method == 'POST').length, previousPosts);
    expect(await auth.logout(), isNull);
    expect(vault.value, isNull);
  });
  test(
    'write-preserving redirects never automatically replay a POST',
    () async {
      final adapter = FixtureAdapter(
        (_) => body(
          '',
          status: 307,
          headers: {
            'location': ['/ajax/addfavorite.php'],
          },
        ),
      );
      final transport = client(adapter);
      addTearDown(transport.close);
      await expectLater(
        transport.post(
          Uri.parse('$javbusOrigin/ajax/addfavorite.php'),
          {},
          referer: Uri.parse('$javbusOrigin/DEMO-001'),
        ),
        throwsA(isA<CatalogFailure>()),
      );
      expect(adapter.calls, hasLength(1));
    },
  );
  test('custom forum header verifies declared UID and logout without requiring the default Discuz theme', () {
    final p = page(
      '''<script>var discuz_uid = '42';</script><nav><a href="home.php?mod=space&uid=42">虚构用户</a><a href="member.php?mod=logging&action=logout&formhash=fixture">退出</a></nav>''',
      path: '/forum/',
    );
    expect(JavbusAuthParser.user(p)!.uid, '42');
    expect(JavbusAuthParser.user(p)!.name, '虚构用户');
    expect(
      JavbusAuthParser.user(
        page(
          '<script>var discuz_uid="0";</script><a href="member.php?mod=logging&action=login">登录</a>',
          path: '/forum/',
        ),
      ),
      isNull,
    );
    expect(
      () => JavbusAuthParser.user(
        page(
          '<a href="member.php?mod=logging&action=logout">退出</a><a href="home.php?mod=space&uid=999">非账号帖子作者</a>',
          path: '/forum/',
        ),
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('logout cookie replacement discards a late response instead of reviving the previous session', () async {
    final adapter = DelayedAdapter();
    final transport = JavbusClient(dio: Dio()..httpClientAdapter = adapter);
    addTearDown(transport.close);
    final request = transport.get(
      Uri.parse('$javbusOrigin/forum/'),
      allowLogin: true,
    );
    await Future<void>.delayed(Duration.zero);
    transport.replaceCookies(SiteCookieJar());
    adapter.response.complete(
      body(
        guestPage,
        headers: {
          'set-cookie': ['auth=old-fixture; Path=/; Secure; HttpOnly'],
        },
      ),
    );
    await expectLater(request, throwsA(isA<CatalogFailure>()));
    expect(
      await transport.cookies.loadForRequest(Uri.parse('$javbusOrigin/')),
      isEmpty,
    );
  });
  test('login parses only server fields and fixed captcha protocol without executing script', () {
    final f = JavbusAuthParser.login(
      page(fixture('auth-login'), path: '/forum/member.php'),
    );
    expect(
      f.fields.keys,
      containsAll(['formhash', 'referer', 'seccodehash', 'seccodemodid']),
    );
    expect(f.fields['seccodehash'], 'fixturecode');
    expect(f.captchaScript!.queryParameters['action'], 'update');
    expect(
      JavbusAuthParser.captchaImage(
        JavbusPage(
          f.captchaScript!,
          200,
          page('').document,
          source: 'var a=\'<img src="misc.php?mod=seccode&update=fixture&idhash=fixturecode">\';',
        ),
      ).queryParameters['update'],
      'fixture',
    );
    expect(
      () => JavbusAuthParser.login(
        page(
          fixture('auth-login').replaceAll(
            'action="member.php',
            'action="https://external.test/member.php',
          ),
          path: '/forum/member.php',
        ),
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('cookie secure snapshot retains scope, flags, expiry and max-age creation clock', () async {
    final jar = SiteCookieJar();
    await jar.saveFromResponse(Uri.parse('$javbusOrigin/forum/'), [
      Cookie.fromSetCookieValue(
        'auth=fixture; Path=/forum; Secure; HttpOnly; Max-Age=3600',
      ),
      Cookie.fromSetCookieValue('expired=fixture; Path=/; Max-Age=0'),
      Cookie.fromSetCookieValue(
        'expiredsecure=fixture; Path=/forum; Secure; Max-Age=0',
      ),
    ]);
    final restored = decodeCookies(
      jsonDecode(jsonEncode(encodeCookies(jar))) as Map<String, dynamic>,
    );
    expect(await restored.loadForRequest(Uri.parse('$javbusOrigin/')), isEmpty);
    final cookies = await restored.loadForRequest(
      Uri.parse('$javbusOrigin/forum/home.php'),
    );
    expect(cookies.single.name, 'auth');
    expect(cookies.single.httpOnly, isTrue);
    expect(cookies.single.secure, isTrue);
    expect(
      await restored.loadForRequest(Uri.parse('http://www.javbus.com/forum/')),
      isEmpty,
    );
    expect(
      await restored.loadForRequest(Uri.parse('https://other.test/forum/')),
      isEmpty,
    );
  });
  test('verified identity establishes encrypted session; password, answer and captcha never persist', () async {
    final site = FakeSite(), vault = MemorySession();
    final auth = await authenticated(site, vault);
    addTearDown(auth.dispose);
    expect(auth.verified, isTrue);
    expect(auth.user!.owner, 'javbus:user:42');
    expect(vault.value, contains('fake-42'));
    expect(vault.value, isNot(contains('fixture-password')));
    expect(vault.value, isNot(contains('DEMO')));
    final request = site.calls.singleWhere((r) => r.method == 'POST');
    expect((request.data as Map)['password'], 'fixture-password');
    expect(request.contentType, Headers.formUrlEncodedContentType);
  });
  test('secure storage failure and HTTP 200 failure cannot become successful login', () async {
    final site = FakeSite()..rejectLogin = true;
    final vault = MemorySession();
    final auth = AuthRepository(
      store: vault,
      client: site.transport(),
      loginClient: site.transport,
    );
    addTearDown(auth.dispose);
    await auth.beginLogin();
    await expectLater(
      auth.login(username: 'x', password: 'wrong', captcha: 'x'),
      throwsA(isA<CatalogFailure>()),
    );
    expect(auth.verified, isFalse);
    expect(vault.value, isNull);
    site.rejectLogin = false;
    vault.fail = true;
    await expectLater(
      auth.login(username: 'x', password: 'fixture-password', captcha: 'x'),
      throwsStateError,
    );
    expect(auth.user, isNull);
    expect(auth.verified, isFalse);
  });
  test('restore verifies UID without reading favorites; expiry blocks writes and clears secrets', () async {
    final site = FakeSite(), vault = MemorySession();
    final initial = await authenticated(site, vault);
    initial.dispose();
    final auth = AuthRepository(
      store: vault,
      client: site.transport(),
      loginClient: site.transport,
    );
    addTearDown(auth.dispose);
    final count = site.calls.length;
    await auth.initialize();
    expect(site.calls.length, count);
    expect(auth.verified, isFalse);
    expect(auth.user!.uid, '42');
    await auth.verify();
    expect(auth.verified, isTrue);
    expect(vault.writes, 1);
    expect(site.calls.where((r) => r.uri.path.startsWith('/member/')), isEmpty);
    site.expired = true;
    await expectLater(
      auth.requireSession(fresh: true),
      throwsA(isA<CatalogFailure>()),
    );
    expect(auth.verified, isFalse);
    expect(vault.value, isNull);
    expect(site.posts, 0);
  });
  test('favorite controls distinguish movie, actress and unrelated studio opaque values', () {
    final controls = JavbusParser.favoriteControls(
      page(moviePage(selected: true), path: '/DEMO-001'),
    );
    expect(
      controls.keys,
      unorderedEquals([
        'javbus:movie:DEMO-001',
        'javbus:actress:alpha',
        'javbus:studio:demo',
      ]),
    );
    expect(controls['javbus:movie:DEMO-001']!.code, 'movie-opaque');
    expect(controls['javbus:movie:DEMO-001']!.selected, isTrue);
    expect(controls['javbus:actress:alpha']!.selected, isFalse);
    final flat = JavbusParser.favoriteControls(
      page(
        moviePage()
            .replaceAll(
              '<ul><li><div class="star-name">',
              '<p><span class="star-name">',
            )
            .replaceAll(
              '</a></div><span class="starfav">',
              '</a></span><span class="starfav">',
            )
            .replaceAll('</span></span></li></ul>', '</span></span></p>'),
        path: '/DEMO-001',
      ),
    );
    expect(flat.keys, unorderedEquals(controls.keys));
    expect(flat['javbus:actress:alpha']!.code, 'actress-opaque');
    final separate = JavbusParser.favoriteControls(
      page(
        '${moviePage().replaceFirst('<ul><li><div class="star-name"><a href="/star/alpha">林间</a></div><span class="starfav">', '<p><span class="genre"><a href="/star/alpha">林间</a></span><span class="starfav">').replaceFirst('</span></span></li></ul>', '</span></span></p>')}<ul><li><div class="star-name"><a href="/star/alpha">林间</a></div></li></ul>',
        path: '/DEMO-001',
      ),
    );
    expect(separate['javbus:actress:alpha']!.code, 'actress-opaque');
  });
  test('favorite write is verified, idempotent and obtains actress control through an actual film', () async {
    final site = FakeSite(), vault = MemorySession();
    final auth = await authenticated(site, vault);
    addTearDown(auth.dispose);
    final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
    final remote = SiteFavorites(auth, repo);
    final movie = (await repo.load('javbus:movie:DEMO-001'))!;
    await remote.set(movie, true);
    expect(site.selected, isTrue);
    expect(site.posts, 1);
    await remote.set(movie, true);
    expect(site.posts, 1);
    final actress = (await repo.load('javbus:actress:alpha'))!;
    await remote.set(actress, true);
    expect(site.actress, isTrue);
    expect(site.posts, 2);
    final post = site.calls
        .where((r) => r.uri.path == '/ajax/addfavorite.php')
        .last;
    expect(post.uri.queryParameters['code'], 'actress-opaque');
    expect(post.headers['referer'], '$javbusOrigin/DEMO-001');
  });
  test('actor lookup never requests the directory as a film, including old summaries', () async {
    final site = ActorFallbackSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
    final directory = await repo.fetch(const FeedQuery(ContentKind.actress), 0);
    final entry = directory.items.first;
    final actor = (await repo.load(entry.id))!;
    final legacy = CatalogItem(
      id: actor.id,
      kind: actor.kind,
      title: actor.title,
      subtitle: '',
      body: '',
      actressInfo: actor.actressInfo,
      favoritePageUrl: '$javbusOrigin/actresses',
    );
    expect(await SiteFavorites(auth, repo).status(legacy), isFalse);
    expect(site.calls.where((r) => r.uri.path == '/actresses'), hasLength(1));
    expect(entry.favoritePageUrl, isNull);
    expect(repo.find(actor.id)?.favoritePageUrl, isNull);
    expect(site.posts, 0);
  });

  test('a saved film supplies the actor source across a directory refresh, never the selected state', () async {
    final site = ActorFallbackSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final root = await Directory.systemTemp.createTemp('actor-source-');
    addTearDown(() => root.delete(recursive: true));
    final disk = DiskCache(() async => root);
    JavbusCatalogRepository open() => JavbusCatalogRepository(
      MemoryStore(),
      client: auth.client,
      cache: disk,
    );
    const movie = 'javbus:movie:DEMO-001';
    const id = 'javbus:actress:alpha';
    final initial = open();
    await initial.load(movie);
    await initial.load(id);
    final repo = open();
    await repo.load(movie);
    await repo.fetch(const FeedQuery(ContentKind.actress), 0);
    final actor = (await repo.load(id))!;
    expect(actor.actressInfo?.firstWorks, isNull);
    site.actress = true;
    final before = site.calls.toSet();
    expect(await SiteFavorites(auth, repo).status(actor), isTrue);
    expect(
      site.calls.where((r) => !before.contains(r)).map((r) => r.uri.path),
      ['/DEMO-001'],
    );
    expect(site.posts, 0);
  });

  test(
    'actor lookup reads each film once across aliases, search and works',
    () async {
      final site = ActorFallbackSite()..missingAll = true;
      final auth = await authenticated(site, MemorySession());
      addTearDown(auth.dispose);
      final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
      final actor = (await repo.load('javbus:actress:alpha'))!;
      final entry = CatalogItem(
        id: actor.id,
        kind: actor.kind,
        title: actor.title,
        subtitle: '',
        body: '',
        actressInfo: actor.actressInfo,
        favoritePageUrl: '$javbusOrigin/demo-002?from=list#cast',
      );
      await expectLater(
        SiteFavorites(auth, repo).status(entry),
        throwsA(isA<CatalogFailure>()),
      );
      final films = site.calls.where(
        (r) => r.uri.path.toUpperCase().startsWith('/DEMO-'),
      );
      expect(films.map((r) => r.uri.toString()), [
        '$javbusOrigin/demo-002',
        '$javbusOrigin/DEMO-001',
      ]);
      expect(site.posts, 0);
    },
  );

  test(
    'a missing candidate cannot supply an actor control from its error page',
    () async {
      final site = ActorFallbackSite()
        ..firstFilmResponse = body(moviePage(actress: true), status: 404);
      final auth = await authenticated(site, MemorySession());
      addTearDown(auth.dispose);
      final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
      final actor = (await repo.load('javbus:actress:alpha'))!;
      expect(await SiteFavorites(auth, repo).status(actor), isFalse);
      expect(site.calls.where((r) => r.uri.path == '/DEMO-001'), hasLength(1));
      expect(site.posts, 0);
    },
  );

  for (final (status, markup, kind) in [
    (429, '', CatalogFailureKind.rateLimited),
    (403, '', CatalogFailureKind.denied),
    (200, '<form id="challenge-form"></form>', CatalogFailureKind.verification),
    (200, '<div id="ageVerify"></div>', CatalogFailureKind.verification),
  ]) {
    test('actor lookup stops on restricted search ($status $markup)', () async {
      final site = ActorFallbackSite()
        ..searchResponse = body(markup, status: status);
      final auth = await authenticated(site, MemorySession());
      addTearDown(auth.dispose);
      final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
      final actor = (await repo.load('javbus:actress:alpha'))!;
      await expectLater(
        SiteFavorites(auth, repo).set(actor, true),
        throwsA(isA<CatalogFailure>().having((e) => e.kind, 'kind', kind)),
      );
      expect(site.calls.where((r) => r.uri.path == '/DEMO-001'), isEmpty);
      expect(site.posts, 0);
    });
  }

  test(
    'actor lookup can still use remaining works when search is unavailable',
    () async {
      final site = ActorFallbackSite()..searchResponse = body('', status: 503);
      final auth = await authenticated(site, MemorySession());
      addTearDown(auth.dispose);
      final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
      final actor = (await repo.load('javbus:actress:alpha'))!;
      expect(await SiteFavorites(auth, repo).status(actor), isFalse);
      expect(site.calls.where((r) => r.uri.path == '/DEMO-001'), hasLength(1));
      expect(site.posts, 0);
    },
  );

  test('actor detail skips a film missing the exact actor control and verifies one write', () async {
    final site = ActorFallbackSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
    final remote = SiteFavorites(auth, repo);
    final actor = (await repo.load('javbus:actress:alpha'))!;
    expect(await remote.status(actor), isFalse);
    // Looking up another actor must not displace the first one's source.
    final unrelated = CatalogItem(
      id: 'javbus:actress:unrelated',
      kind: ContentKind.actress,
      title: '示例',
      subtitle: '',
      body: '',
      favoritePageUrl: '$javbusOrigin/DEMO-002',
    );
    await remote.status(unrelated);
    final before = site.calls.toSet();
    await remote.set(actor, true);
    final requests = site.calls
        .where((r) => !before.contains(r))
        .map((r) => r.uri.path);
    expect(requests.where((path) => path.startsWith('/search/')), isEmpty);
    expect(requests.where((path) => path == '/DEMO-002'), isEmpty);
    expect(
      requests.where((path) => path == '/DEMO-001'),
      hasLength(2),
      reason: 'fresh control plus readback',
    );
    expect(site.actress, isTrue);
    expect(site.posts, 1);
    expect(
      site.calls
          .where((r) => r.uri.path == '/ajax/addfavorite.php')
          .single
          .headers['referer'],
      '$javbusOrigin/DEMO-001',
    );
    expect(await remote.status(actor), isTrue);
  });
  test('actor detail retains proven source after summary replacement and searches exact identity when works only show aliases', () async {
    final site = ActorFallbackSite()..onlyUnrelatedWorks = true;
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
    await repo.load('javbus:movie:DEMO-001');
    final actor = (await repo.load('javbus:actress:alpha'))!;
    expect(repo.find(actor.id)?.favoritePageUrl, '$javbusOrigin/DEMO-001');
    final remote = SiteFavorites(auth, repo);
    expect(await remote.status(actor), isFalse);
    expect(site.calls.where((r) => r.uri.path.startsWith('/search/')), isEmpty);
    final freshRepo = JavbusCatalogRepository(
      MemoryStore(),
      client: auth.client,
    );
    final directActor = (await freshRepo.load(actor.id))!;
    await SiteFavorites(auth, freshRepo).set(directActor, true);
    expect(site.actress, isTrue);
    expect(site.posts, 1);
    expect(
      site.calls.where((r) => r.uri.path.startsWith('/search/')),
      hasLength(1),
    );
  });
  test(
    'actor lookup cannot use another actor control or send a speculative write',
    () async {
      final site = ActorFallbackSite()..missingAll = true;
      final auth = await authenticated(site, MemorySession());
      addTearDown(auth.dispose);
      final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
      final actor = (await repo.load('javbus:actress:alpha'))!;
      await expectLater(
        SiteFavorites(auth, repo).set(actor, true),
        throwsA(isA<CatalogFailure>()),
      );
      expect(site.posts, 0);
    },
  );
  test('uncertain favorite response is re-read and never blindly posts a second toggle', () async {
    final site = FakeSite()..failAfterWrite = true;
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final repo = JavbusCatalogRepository(MemoryStore(), client: auth.client);
    final remote = SiteFavorites(auth, repo);
    final item = (await repo.load('javbus:movie:DEMO-001'))!;
    await remote.set(item, true);
    expect(site.posts, 1);
    await remote.set(item, true);
    expect(site.posts, 1);
    site.failAfterWrite = false;
    site.failBeforeWrite = true;
    await expectLater(remote.set(item, false), throwsA(isA<CatalogFailure>()));
    expect(site.selected, isTrue);
    expect(site.posts, 2);
  });
  test('retry after a local cache failure reconciles a successful remote write without toggling again', () async {
    final site = FakeSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final store = MemoryStore();
    final c = await containerFor(auth, store);
    addTearDown(c.dispose);
    final item = (await c.read(catalogProvider).load('javbus:movie:DEMO-001'))!;
    store.failWrites = true;
    await expectLater(
      c.read(favoritesProvider.notifier).toggle(item.id, item: item),
      throwsStateError,
    );
    expect(site.selected, isTrue);
    expect(site.posts, 1);
    expect(c.read(favoritesProvider).requireValue, isNot(contains(item.id)));
    store.failWrites = false;
    await c.read(favoritesProvider.notifier).toggle(item.id, item: item);
    expect(site.posts, 1);
    expect(c.read(favoritesProvider).requireValue, contains(item.id));
  });
  test('manual sync reads only current domain and failed later page preserves every local category', () async {
    final site = FakeSite(), vault = MemorySession();
    final auth = await authenticated(site, vault);
    addTearDown(auth.dispose);
    final store = MemoryStore();
    store.savedFor('javbus:user:42').addAll([
      'javbus:movie:OLD-001',
      'javbus:actress:kept',
    ]);
    final c = await containerFor(auth, store);
    addTearDown(c.dispose);
    expect(site.calls.where((r) => r.uri.path.startsWith('/member/')), isEmpty);
    site.failSecond = true;
    await expectLater(
      c.read(favoritesProvider.notifier).refresh(kind: ContentKind.movie),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      store.savedFor('javbus:user:42'),
      containsAll(['javbus:movie:OLD-001', 'javbus:actress:kept']),
    );
    site.failSecond = false;
    await c.read(favoritesProvider.notifier).refresh(kind: ContentKind.movie);
    expect(
      store.savedFor('javbus:user:42'),
      unorderedEquals([
        'javbus:movie:DEMO-001',
        'javbus:movie:DEMO-002',
        'javbus:actress:kept',
      ]),
    );
    expect(site.calls.where((r) => r.uri.path.contains('sort=4')), isEmpty);
    const orderKey = 'favorite-order/javbus:user:42/movie';
    expect(
      (await store.records(orderKey))[orderKey],
      'javbus:movie:DEMO-001\njavbus:movie:DEMO-002',
    );
    final saved = await c.read(
      favoriteItemsProvider(('javbus:user:42', ContentKind.movie)).future,
    );
    expect(
      saved.firstWhere((e) => e.item.id == 'javbus:movie:DEMO-001').recentOrder,
      0,
    );
    expect(
      saved.firstWhere((e) => e.item.id == 'javbus:movie:DEMO-002').recentOrder,
      1,
    );
  });
  test('guest and account caches remain isolated through logout and a different account login', () async {
    final site = FakeSite(), vault = MemorySession();
    final auth = await authenticated(site, vault);
    addTearDown(auth.dispose);
    final store = MemoryStore();
    store.savedFor('javbus:guest').add('javbus:movie:GUEST-001');
    store.savedFor('javbus:user:42').add('javbus:movie:ACCOUNT-001');
    store.savedFor('javbus:user:77').add('javbus:actress:second');
    final c = await containerFor(auth, store);
    addTearDown(c.dispose);
    expect(await c.read(favoritesProvider.future), {
      'javbus:movie:ACCOUNT-001',
    });
    await auth.logout();
    await Future<void>.delayed(Duration.zero);
    expect(vault.value, isNull);
    expect(await c.read(favoritesProvider.future), {'javbus:movie:GUEST-001'});
    site.uid = '77';
    site.expired = false;
    await auth.beginLogin();
    await auth.login(
      username: 'second',
      password: 'fixture-password',
      captcha: 'DEMO',
    );
    await Future<void>.delayed(Duration.zero);
    expect(await c.read(favoritesProvider.future), {'javbus:actress:second'});
    expect(store.savedFor('javbus:user:42'), {'javbus:movie:ACCOUNT-001'});
    expect(site.posts, 0);
  });
  test(
    'old detail favorite state cannot overwrite a newer confirmed mutation',
    () async {
      final site = FakeSite(), vault = MemorySession();
      final auth = await authenticated(site, vault);
      addTearDown(auth.dispose);
      final store = MemoryStore();
      final c = await containerFor(auth, store);
      addTearDown(c.dispose);
      final item = (await c
          .read(catalogProvider)
          .load('javbus:movie:DEMO-001'))!;
      await c.read(favoritesProvider.notifier).toggle(item.id, item: item);
      await c.read(favoritesProvider.notifier).observe(item);
      expect(
        (await c.read(favoritesProvider.future)).contains(item.id),
        isTrue,
      );
      expect(site.selected, isTrue);
    },
  );
}
