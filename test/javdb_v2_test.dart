import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/javdb_client.dart';
import 'package:jnext/features/javdb/javdb_device_auth.dart';
import 'package:jnext/features/javdb/javdb_models.dart';
import 'package:jnext/features/javdb/javdb_session_store.dart';

import 'javdb_test.dart' show Adapter, jsonBody, now, device;
import 'support/javdb_device_store.dart';

Map<String, dynamic> enrollment([int? time]) => {
  'device_id': 'fixture-key.fixture-device-00000001',
  'device_secret': List.filled(64, '1').join(),
  'server_time': time ?? now.millisecondsSinceEpoch ~/ 1000,
};

JavdbClient client(Adapter adapter, FixtureJavdbDeviceStore store) {
  final result = JavdbClient(
    deviceUuid: device,
    deviceStore: store,
    dio: Dio()..httpClientAdapter = adapter,
    clock: () => now,
  );
  addTearDown(result.close);
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('V2 bootstrap matches an independent HMAC golden vector', () {
    final body = jsonEncode({
      'platform': 'android',
      'app_version': 'official',
      'app_version_number': '1.9.44',
    });
    final headers = JavdbV2Signing.headers(
      method: 'POST',
      uri: Uri.https('apidd.spthgb.com', '/api/v2/devices'),
      bodyHash: sha256.convert(utf8.encode(body)).toString(),
      timestamp: 1784134914,
      nonce: 'ABCDEFGHIJKLMNOPQRSTUVWX',
    );
    expect(
      headers['X-JD-Sign'],
      '28e6c56ed43195c37f838778e954013e19e2295c6d21bc3fd5a4d0eaadaba93e',
    );
    expect(headers['X-JD-Key'], 'zgderkluz0');
    expect(headers.keys, isNot(contains('jdsignature')));
  });

  test('canonical binds exact encoded query order, body, nonce and device', () {
    final uri = Uri.parse(
      'https://apidd.spthgb.com/api/v2/search?q=a%2Bb+%E6%BC%94%E5%91%98&page=1',
    );
    final canonical = JavdbV2Signing.canonical(
      method: 'get',
      uri: uri,
      bodyHash: 'body-hash',
      timestamp: 123,
      nonce: 'nonce',
      identity: 'fixture-device',
    );
    expect(
      canonical,
      'JD2\nGET\n/api/v2/search\nq=a%2Bb+%E6%BC%94%E5%91%98&page=1\nbody-hash\n123\nnonce\nfixture-device',
    );
    expect(
      RegExp(r'^[A-Za-z0-9]{24}$').hasMatch(JavdbV2Signing.nonce()),
      isTrue,
    );
    expect(JavdbV2Signing.nonce(), isNot(JavdbV2Signing.nonce()));
  });

  test('concurrent first reads share one enrollment and securely save before reading', () async {
    final gate = Completer<ResponseBody>();
    final store = FixtureJavdbDeviceStore(empty: true);
    final adapter = Adapter((o) {
      if (o.uri.path == '/api/v2/devices') return gate.future;
      expect(store.writes, 1);
      return jsonBody({});
    });
    final c = client(
      adapter,
      store,
    )..replaceSession(JavdbSession(token: 'fixture-token', deviceUuid: device));
    final first = c.request('/api/v1/users');
    final second = c.request('/api/v1/startup');
    await pumpEventQueue();
    expect(adapter.calls, hasLength(1));
    final boot = adapter.calls.single;
    expect(boot.headers['Authorization'], isNull);
    expect(boot.headers['X-JD-Device'], isNull);
    expect(boot.contentType, Headers.jsonContentType);
    final raw = boot.data as String;
    expect(jsonDecode(raw), containsPair('platform', 'android'));
    gate.complete(
      jsonBody(enrollment(now.millisecondsSinceEpoch ~/ 1000 + 90)),
    );
    await Future.wait([first, second]);
    expect(store.writes, 1);
    for (final o in adapter.calls.skip(1)) {
      expect(
        o.headers['X-JD-Ts'],
        '${now.millisecondsSinceEpoch ~/ 1000 + 90}',
      );
      expect(o.headers['X-JD-Device'], store.value!.id);
      expect(o.headers['Authorization'], 'Bearer fixture-token');
      expect(o.headers['jdsignature'], isNull);
      expect(o.headers['X-JD-Key'], isNull);
    }
  });

  test('restored device avoids enrollment; account replacement cannot reuse stale reads', () async {
    final gate = Completer<JavdbDeviceAuth?>();
    final store = _DelayedStore(gate);
    final adapter = Adapter((_) => jsonBody({}));
    final c = JavdbClient(
      deviceUuid: device,
      deviceStore: store,
      dio: Dio()..httpClientAdapter = adapter,
      clock: () => now,
    );
    addTearDown(c.close);
    final pending = c.request('/api/v1/users');
    c.replaceSession(
      JavdbSession(token: 'new-fixture-token', deviceUuid: device),
    );
    gate.complete(FixtureJavdbDeviceStore().value);
    await expectLater(pending, throwsA(isA<JavdbFailure>()));
    expect(adapter.calls, isEmpty);
    await c.request('/api/v1/users');
    expect(
      adapter.calls.single.headers['Authorization'],
      'Bearer new-fixture-token',
    );
  });

  test(
    'failed enrollment never falls back; next explicit read can retry',
    () async {
      var boots = 0;
      final adapter = Adapter((o) {
        if (o.uri.path == '/api/v2/devices') {
          if (++boots == 1) {
            return jsonBody({}, success: 0, action: 'InvalidAppKey');
          }
          return jsonBody(enrollment());
        }
        return jsonBody({});
      });
      final c = client(adapter, FixtureJavdbDeviceStore(empty: true));
      await expectLater(
        c.request('/api/v1/users'),
        throwsA(isA<JavdbFailure>()),
      );
      expect(adapter.calls, hasLength(1));
      await c.request('/api/v1/users');
      expect(adapter.calls, hasLength(3));
      expect(
        adapter.calls.every((o) => !o.headers.containsKey('jdsignature')),
        isTrue,
      );
    },
  );

  test(
    'expired device never replays a write or clears account token',
    () async {
      var writes = 0;
      final store = FixtureJavdbDeviceStore();
      final adapter = Adapter((o) {
        if (o.uri.path == '/api/v2/devices') return jsonBody(enrollment());
        if (o.method == 'POST') {
          writes++;
          return jsonBody({}, success: 0, action: 'DeviceExpired');
        }
        return jsonBody({});
      });
      final c = client(adapter, store)
        ..replaceSession(
          JavdbSession(token: 'fixture-token', deviceUuid: device),
        );
      await expectLater(
        c.request(
          '/api/v1/actors/fixture/collect_actions',
          method: 'POST',
          multipart: true,
        ),
        throwsA(
          isA<JavdbFailure>().having(
            (e) => e.action,
            'device error',
            'DeviceExpired',
          ),
        ),
      );
      expect(writes, 1);
      expect(store.clears, 1);
      await c.request('/api/v1/users');
      expect(writes, 1);
      expect(
        adapter.calls.last.headers['Authorization'],
        'Bearer fixture-token',
      );
      expect(
        adapter.calls.where((o) => o.uri.path == '/api/v2/devices'),
        hasLength(1),
      );
    },
  );

  test(
    'clock skew corrects only the next explicit request without replay',
    () async {
      var calls = 0;
      final adapter = Adapter(
        (_) => ++calls == 1
            ? jsonBody(
                {'server_time': now.millisecondsSinceEpoch ~/ 1000 + 120},
                success: 0,
                action: 'ClockSkew',
              )
            : jsonBody({}),
      );
      final c = client(adapter, FixtureJavdbDeviceStore());
      await expectLater(
        c.request('/api/v1/users'),
        throwsA(isA<JavdbFailure>()),
      );
      expect(calls, 1);
      await c.request('/api/v1/users');
      expect(
        adapter.calls.last.headers['X-JD-Ts'],
        '${now.millisecondsSinceEpoch ~/ 1000 + 120}',
      );
    },
  );

  test(
    'form digest matches actual encoding; multipart explicitly uses UNSIGNED',
    () async {
      final store = FixtureJavdbDeviceStore();
      final adapter = Adapter((_) => jsonBody({}));
      final c = client(adapter, store);
      for (final multipart in [false, true]) {
        await c.request(
          '/api/v1/auth/captcha',
          method: 'POST',
          multipart: multipart,
          anonymous: true,
          parameters: {'fixture': 'a+b 演员&'},
        );
        final o = adapter.calls.last;
        final body = multipart
            ? 'UNSIGNED'
            : sha256
                  .convert(
                    utf8.encode(
                      Transformer.urlEncodeMap(o.data as Map<String, dynamic>),
                    ),
                  )
                  .toString();
        final canonical = JavdbV2Signing.canonical(
          method: 'POST',
          uri: o.uri,
          bodyHash: body,
          timestamp: int.parse(o.headers['X-JD-Ts'] as String),
          nonce: o.headers['X-JD-Nonce'] as String,
          identity: store.value!.id,
        );
        expect(
          o.headers['X-JD-Sign'],
          Hmac(
            sha256,
            utf8.encode(store.value!.secret),
          ).convert(utf8.encode(canonical)).toString(),
        );
        expect(o.headers['Authorization'], isNull);
      }
    },
  );

  test('close during enrollment cannot save late credentials or issue the waiting read', () async {
    final gate = Completer<ResponseBody>();
    final adapter = Adapter((_) => gate.future);
    final store = FixtureJavdbDeviceStore(empty: true);
    final c = client(adapter, store);
    final pending = c.request('/api/v1/users');
    await pumpEventQueue();
    c.close();
    gate.complete(jsonBody(enrollment()));
    await expectLater(pending, throwsA(isA<JavdbFailure>()));
    expect(store.writes, 0);
    expect(adapter.calls, hasLength(1));
  });

  test(
    'device secure storage survives account clearing and is host isolated',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      const devices = SecureJavdbDeviceStore();
      const accounts = SecureJavdbSessionStore();
      final value = FixtureJavdbDeviceStore().value!;
      await devices.write('apidd.spthgb.com', value);
      await accounts.write(
        JavdbSession(token: 'fixture-token', deviceUuid: device).encode(),
      );
      await accounts.clear();
      expect((await devices.read('apidd.spthgb.com'))!.id, value.id);
      expect(await devices.read('apidd.czssdgz.com'), isNull);
      expect(value.toString(), isNot(contains(value.secret)));
      await devices.clear('apidd.spthgb.com');
      expect(await devices.read('apidd.spthgb.com'), isNull);
    },
  );
  test('login cannot send incomplete device metadata or attach it to another route', () async {
    final adapter = Adapter((_) => jsonBody({}));
    final c = client(adapter, FixtureJavdbDeviceStore());
    await expectLater(
      c.request('/api/v1/sessions', method: 'POST', authIdentity: true),
      throwsA(isA<JavdbFailure>()),
    );
    await expectLater(
      c.request('/api/v1/users', authIdentity: true),
      throwsArgumentError,
    );
    expect(adapter.calls, isEmpty);
  });

  test(
    'account change while device metadata loads prevents login submission',
    () async {
      final gate = Completer<Map<String, String>>();
      final adapter = Adapter((_) => jsonBody({}));
      final c = JavdbClient(
        deviceUuid: device,
        deviceStore: FixtureJavdbDeviceStore(),
        authDeviceInfo: () => gate.future,
        dio: Dio()..httpClientAdapter = adapter,
      );
      addTearDown(c.close);
      final pending = c.request(
        '/api/v1/sessions',
        method: 'POST',
        authIdentity: true,
      );
      c.replaceSession(
        JavdbSession(token: 'new-fixture-token', deviceUuid: device),
      );
      gate.complete(await fixtureAuthDeviceInfo());
      await expectLater(pending, throwsA(isA<JavdbFailure>()));
      expect(adapter.calls, isEmpty);
    },
  );
}

class _DelayedStore implements JavdbDeviceStore {
  _DelayedStore(this.gate);
  final Completer<JavdbDeviceAuth?> gate;
  @override
  Future<JavdbDeviceAuth?> read(String host) => gate.future;
  @override
  Future<void> write(String host, JavdbDeviceAuth value) async {}
  @override
  Future<void> clear(String host) async {}
}
