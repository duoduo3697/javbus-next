import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/javdb_api.dart';
import 'package:jnext/features/javdb/javdb_device_auth.dart';

import 'support/javdb_device_store.dart';

import 'package:jnext/features/javdb/javdb_client.dart';
import 'package:jnext/features/javdb/javdb_images.dart';
import 'package:jnext/features/javdb/javdb_models.dart';
import 'package:jnext/features/javdb/javdb_session_store.dart';

const device = '00000000000000000000000000000001';
const hash = '0000000000000000000000000000000000000000';
final now = DateTime.utc(2026, 7, 15, 17, 1, 54);

class Adapter implements HttpClientAdapter {
  Adapter(this.respond);
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  final calls = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonBody(
  Object? data, {
  int status = 200,
  Object success = 1,
  String? action,
}) => ResponseBody.fromString(
  jsonEncode({'success': success, 'data': data, 'action': action}),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Map<String, dynamic> captchaData([String key = 'fixture-challenge']) => {
  'captcha_type': 'image',
  'captcha_key': key,
  'expires_in': 300,
  'image': base64Encode(ascii.encode('GIF89a fictitious image fixture')),
};

JavdbClient transport(Adapter adapter, {DateTime Function()? clock}) {
  final client = JavdbClient(
    deviceUuid: device,
    deviceStore: FixtureJavdbDeviceStore(),
    authDeviceInfo: fixtureAuthDeviceInfo,
    dio: Dio()..httpClientAdapter = adapter,
    clock: clock ?? () => now,
  );
  addTearDown(client.close);
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'all 34 endpoint method/path contracts are reachable through the Dart API',
    () async {
      final adapter = Adapter((o) {
        if (o.uri.path == '/api/v1/auth/captcha') {
          return jsonBody(captchaData());
        }
        if (o.uri.path == '/api/v1/sessions') {
          return jsonBody({'token': 'fixture-token'});
        }
        return jsonBody({
          'movie': {'id': 'movie', 'number': 'FC2-1234567'},
          'movies': [],
          'actors': [],
          'makers': [],
          'series': [],
          'directors': [],
          'codes': [],
          'tags': [],
          'reviews': [],
          'lists': [],
          'magnets': [
            {'hash': hash},
          ],
        });
      });
      final api = JavdbApi(transport(adapter));
      await api.startup();
      await api.user();
      final challenge = await api.loginCaptcha();
      await api.login(
        username: 'fixture-user',
        password: 'fixture-password',
        challenge: challenge,
        answer: 'abc',
      );
      await api.search('FC2-PPV-1234567');
      await api.tags();
      await api.browse();
      for (final kind in JavdbEntity.values) {
        await api.entity(kind, 'entity');
      }
      await api.movie('movie');
      await api.magnets('movie');
      await api.comments('movie');
      await api.movieRankings();
      await api.actorRankings();
      await api.actorRecommendations();
      await api.playbackRankings();
      await api.top250();
      for (final kind in JavdbEntity.values) {
        await api.collected(kind);
      }
      await api.reviewMovies(JavdbWatchStatus.wantWatch);
      await api.recentViewed();
      await api.markMovie('movie', JavdbWatchStatus.wantWatch);
      await api.deleteReview('movie', '123456789012345678');
      await api.myLists();
      await api.list('list');
      await api.relatedLists('movie');
      await api.simpleLists('movie');
      await api.addToList('list', 'movie');
      await api.removeFromList('list', 'movie');

      final expected = <String>{
        'GET /api/v1/startup',
        'GET /api/v1/users',
        'POST /api/v1/auth/captcha',
        'POST /api/v1/sessions',
        'GET /api/v2/search',
        'GET /api/v2/tags',
        'GET /api/v1/movies/tags',
        'GET /api/v1/actors/entity',
        'GET /api/v1/series/entity',
        'GET /api/v1/makers/entity',
        'GET /api/v1/directors/entity',
        'GET /api/v1/codes/entity',
        'GET /api/v4/movies/movie',
        'GET /api/v1/movies/movie/magnets',
        'GET /api/v1/movies/movie/reviews',
        'GET /api/v1/rankings',
        'GET /api/v1/rankings/actors',
        'GET /api/v1/actors/recommend',
        'GET /api/v1/rankings/playback',
        'GET /api/v1/movies/top',
        'GET /api/v1/users/collected_actors',
        'GET /api/v1/users/collected_series',
        'GET /api/v1/users/collected_makers',
        'GET /api/v1/users/collected_directors',
        'GET /api/v1/users/collected_codes',
        'GET /api/v2/users/review_movies',
        'GET /api/v1/users/recent_viewed',
        'POST /api/v1/movies/movie/reviews',
        'DELETE /api/v1/movies/movie/reviews/123456789012345678',
        'GET /api/v1/lists',
        'GET /api/v1/lists/list',
        'GET /api/v1/lists/related',
        'GET /api/v1/lists/simple',
        'POST /api/v1/lists/list/movie_actions',
      };
      expect(expected, hasLength(34));
      expect(
        adapter.calls.map((o) => '${o.method} ${o.uri.path}').toSet(),
        expected,
      );
      final search = adapter.calls.singleWhere(
        (o) => o.uri.path == '/api/v2/search',
      );
      expect(search.uri.queryParameters, containsPair('q', 'FC2-1234567'));
      expect(search.uri.queryParameters, containsPair('movie_type', '3'));
      final feed = adapter.calls.singleWhere(
        (o) => o.uri.path == '/api/v1/movies/tags',
      );
      expect(feed.uri.queryParameters['filter_by'], '3:t:::::');
      final actorRanking = adapter.calls.singleWhere(
        (o) => o.uri.path == '/api/v1/rankings/actors',
      );
      expect(actorRanking.uri.queryParameters['type'], '0');
      expect(actorRanking.uri.queryParameters.containsKey('period'), isFalse);
      final login = adapter.calls.singleWhere(
        (o) => o.uri.path == '/api/v1/sessions',
      );
      expect(
        login.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
      final fields = Map.fromEntries((login.data as FormData).fields);
      expect(fields['app_version'], 'official');
      expect(fields['app_version_number'], JavdbV2Signing.version);
      expect(fields['captcha_key'], 'fixture-challenge');
      expect(fields['device_uuid'], device);
      expect(fields['device_name'], 'Fixture client');
      expect(fields['device_model'], 'Fixture model');
      expect(fields['system_version'], 'Fixture system');
      expect(search.uri.queryParameters.containsKey('device_uuid'), isFalse);
      expect(adapter.calls.last.data['name'], 'remove');
    },
  );

  test(
    'FC2 filters, entity masks, rankings and page state are sent to the server',
    () async {
      final adapter = Adapter(
        (_) => jsonBody({'movies': [], 'current_page': 2}),
      );
      final api = JavdbApi(transport(adapter));
      final data = await api.browse(
        flags: ['m', 'c'],
        tags: ['42'],
        year: 2026,
        month: 12,
        page: 2,
        limit: 30,
      );
      expect(data['current_page'], 2);
      expect(
        adapter.calls.last.uri.queryParameters['filter_by'],
        '3:t:m,c:42:2026::12',
      );
      expect(adapter.calls.last.uri.queryParameters['page'], '2');
      await api.entityMovies(JavdbEntity.actor, 'actor', flags: ['m']);
      expect(
        adapter.calls.last.uri.queryParameters['filter_by'],
        '3:a:actor:m::',
      );
      await api.top250(zone: JavdbZone.fc2, year: 2025);
      expect(adapter.calls.last.uri.queryParameters['type'], 'year');
      expect(adapter.calls.last.uri.queryParameters['type_value'], '2025');
      await api.search('fixture', zone: null);
      expect(
        adapter.calls.last.uri.queryParameters.containsKey('movie_type'),
        false,
      );
    },
  );

  test(
    'number resolution never chooses a fuzzy or ambiguous first result',
    () async {
      var rows = <Map<String, dynamic>>[
        {'id': 'unrelated', 'number': 'FC2-12345670'},
        {'id': 'exact', 'number': 'FC2-1234567'},
      ];
      final adapter = Adapter((_) => jsonBody({'movies': rows}));
      final api = JavdbApi(transport(adapter));
      expect(await api.resolveMovie('1234567'), 'exact');
      rows = [rows.first];
      await expectLater(
        api.resolveMovie('FC2-PPV-1234567'),
        throwsA(isA<JavdbFailure>()),
      );
      rows = [
        {'id': 'a', 'number': 'FC2-1234567'},
        {'id': 'b', 'number': 'FC2-1234567'},
      ];
      await expectLater(
        api.resolveMovie('FC2-1234567'),
        throwsA(isA<JavdbFailure>()),
      );
    },
  );

  test(
    'HTTP 200 authentication denial is not an empty successful page',
    () async {
      final adapter = Adapter(
        (_) => jsonBody(null, success: 0, action: 'JWTVerificationError'),
      );
      final api = JavdbApi(transport(adapter));
      await expectLater(api.user(), throwsA(isA<JavdbAuthRequired>()));
    },
  );

  test('redirects and non-JSON bodies stop without leaking credentials to another host', () async {
    final adapter = Adapter(
      (_) => ResponseBody.fromString(
        'login',
        302,
        headers: {
          'location': ['https://other.example/'],
        },
      ),
    );
    final api = JavdbApi(
      transport(adapter)..replaceSession(
        JavdbSession(token: 'fixture-secret', deviceUuid: device),
      ),
    );
    await expectLater(api.user(), throwsA(isA<JavdbFailure>()));
    expect(adapter.calls, hasLength(1));
    expect(adapter.calls.single.uri.host, 'apidd.spthgb.com');
    final html = Adapter(
      (_) => ResponseBody.fromString('<html>challenge</html>', 200),
    );
    await expectLater(
      JavdbApi(transport(html)).user(),
      throwsA(isA<JavdbFailure>()),
    );
  });

  test(
    'writes are single-shot and errors never expose request or server secrets',
    () async {
      final adapter = Adapter(
        (_) => throw DioException(
          requestOptions: RequestOptions(
            data: {'password': 'fixture-password'},
          ),
          message: 'fixture-password fixture-token',
        ),
      );
      final api = JavdbApi(transport(adapter));
      await expectLater(
        api.markMovie('movie', JavdbWatchStatus.wantWatch),
        throwsA(
          isA<JavdbFailure>().having(
            (e) => e.toString(),
            'redacted',
            isNot(contains('fixture-password')),
          ),
        ),
      );
      expect(adapter.calls, hasLength(1));
      final hostile = Adapter(
        (_) => ResponseBody.fromString(
          jsonEncode({
            'success': 0,
            'action': 'Rejected',
            'message': 'fixture-password',
          }),
          200,
        ),
      );
      await expectLater(
        JavdbApi(transport(hostile)).user(),
        throwsA(
          isA<JavdbFailure>().having(
            (e) => e.toString(),
            'redacted',
            isNot(contains('fixture-password')),
          ),
        ),
      );
    },
  );

  test('changing account cancels and discards an old response', () async {
    final response = Completer<ResponseBody>();
    final adapter = Adapter((_) => response.future);
    final client = transport(adapter);
    final pending = JavdbApi(client).user();
    final expectation = expectLater(pending, throwsA(isA<JavdbFailure>()));
    client.replaceSession(
      JavdbSession(token: 'new-account', deviceUuid: device),
    );
    response.complete(
      jsonBody({
        'user': {'id': 'old-account'},
      }),
    );
    await expectation;
  });

  test(
    'captcha is one-use, expires and cannot cross device/session boundaries',
    () async {
      var clock = now;
      final adapter = Adapter(
        (o) => o.uri.path.endsWith('captcha')
            ? jsonBody(captchaData())
            : jsonBody({'access_token': 'fixture-token'}),
      );
      final client = transport(adapter, clock: () => clock);
      final api = JavdbApi(client);
      var challenge = await api.loginCaptcha();
      clock = clock.add(const Duration(seconds: 300));
      await expectLater(
        api.login(
          username: 'fixture',
          password: 'fixture',
          challenge: challenge,
          answer: 'abc',
        ),
        throwsA(isA<JavdbFailure>()),
      );
      expect(adapter.calls, hasLength(1));
      challenge = await api.loginCaptcha();
      final session = await api.login(
        username: 'fixture',
        password: 'fixture',
        challenge: challenge,
        answer: 'abc',
      );
      expect(session.token, 'fixture-token');
      await expectLater(
        api.login(
          username: 'fixture',
          password: 'fixture',
          challenge: challenge,
          answer: 'abc',
        ),
        throwsA(isA<JavdbFailure>()),
      );
      expect(
        adapter.calls.where((o) => o.uri.path.endsWith('sessions')),
        hasLength(1),
      );
      expect(session.toString(), isNot(contains('fixture-token')));
    },
  );

  test('a late captcha response cannot replace a newer challenge', () async {
    final first = Completer<ResponseBody>(), second = Completer<ResponseBody>();
    var count = 0;
    final adapter = Adapter((_) => ++count == 1 ? first.future : second.future);
    final api = JavdbApi(transport(adapter));
    final old = api.loginCaptcha();
    final rejected = expectLater(old, throwsA(isA<JavdbFailure>()));
    final current = api.loginCaptcha();
    second.complete(jsonBody(captchaData('new')));
    expect((await current).key, 'new');
    first.complete(jsonBody(captchaData('old')));
    await rejected;
  });

  test(
    'invalid IDs, filters and pages fail before any network request',
    () async {
      final adapter = Adapter((_) => throw StateError('unexpected network'));
      final api = JavdbApi(transport(adapter));
      expect(
        () => api.entity(JavdbEntity.actor, '../other'),
        throwsArgumentError,
      );
      expect(() => api.browse(flags: ['unknown']), throwsArgumentError);
      expect(() => api.browse(month: 13), throwsArgumentError);
      expect(() => api.search('fixture', page: 0), throwsArgumentError);
      await expectLater(api.movie('id?token=fixture'), throwsArgumentError);
      await expectLater(
        api.deleteReview('movie', '1e+18'),
        throwsArgumentError,
      );
      expect(
        () => JavdbClient(
          deviceUuid: device,
          deviceStore: FixtureJavdbDeviceStore(),
          authDeviceInfo: fixtureAuthDeviceInfo,
          host: Uri.parse('https://other.example'),
        ),
        throwsArgumentError,
      );
      expect(adapter.calls, isEmpty);
      expect(
        () => javdbMagnet({'hash': 'bad&dn=injected'}),
        throwsA(isA<JavdbFailure>()),
      );
      expect(javdbMagnet({'hash': hash}), 'magnet:?xt=urn:btih:$hash');
      expect(
        javdbItems({
          'reviews': [
            null,
            {'id': 'fixture'},
          ],
        }, 'reviews'),
        [
          {'id': 'fixture'},
        ],
      );
      expect(
        () => javdbItems({
          'reviews': ['malformed'],
        }, 'reviews'),
        throwsA(isA<JavdbFailure>()),
      );
    },
  );

  test('secure session writes cannot overwrite JavBus or persist extra password fields', () async {
    FlutterSecureStorage.setMockInitialValues({
      'javbus.session.v1': 'existing-site-session',
    });
    const store = SecureJavdbSessionStore();
    await store.write(
      jsonEncode({
        'token': 'fixture-token',
        'deviceUuid': device,
        'password': 'fixture-password',
      }),
    );
    final encoded = (await store.read())!;
    expect(encoded, isNot(contains('password')));
    expect(JavdbSession.decode(encoded).deviceUuid, device);
    await store.clear();
    expect(await store.read(), isNull);
    expect(
      await const FlutterSecureStorage().read(key: 'javbus.session.v1'),
      'existing-site-session',
    );
  });

  test(
    'image payloads accept plain or wrapped bytes and reject HTML and garbage',
    () {
      final jpeg = Uint8List.fromList([255, 216, 255, 224, 0, 16]);
      final wrapped = Uint8List.fromList([151, ...jpeg.map((b) => b ^ 151)]);
      expect(decodeJavdbImage(jpeg), same(jpeg));
      expect(decodeJavdbImage(wrapped), jpeg);
      expect(wrapped, [151, ...jpeg.map((b) => b ^ 151)]);
      expect(
        () => decodeJavdbImage(
          Uint8List.fromList(utf8.encode('<html>login</html>')),
        ),
        throwsA(isA<JavdbFailure>()),
      );
      expect(
        () => decodeJavdbImage(Uint8List(0)),
        throwsA(isA<JavdbFailure>()),
      );
    },
  );

  for (final declared in [true, false]) {
    test(
      'oversized image stops the response stream (declared: $declared)',
      () async {
        const limit = 16 * 1024 * 1024;
        final closed = Completer<void>();
        final stream = StreamController<Uint8List>(onCancel: closed.complete);
        final adapter = Adapter(
          (_) => ResponseBody(
            stream.stream,
            200,
            headers: {
              if (declared) 'content-length': ['${limit + 1}'],
            },
          ),
        );
        final images = JavdbImages(dio: Dio()..httpClientAdapter = adapter);
        addTearDown(images.close);
        addTearDown(() => stream.close());
        final shared = CancelToken();
        final request = images.fetch(
          Uri.parse('https://tp.mllsh.com/large.jpg'),
          cancelToken: shared,
        );
        if (!declared) {
          stream.add(Uint8List(limit)..setAll(0, [255, 216, 255]));
          stream.add(Uint8List(1));
        }
        await expectLater(
          request,
          throwsA(isA<JavdbFailure>().having((e) => e.status, 'status', 200)),
        );
        await closed.future;
        expect(shared.isCancelled, isFalse);
      },
    );
  }

  test(
    'streamed image accepts the exact limit and honors caller cancellation',
    () async {
      const limit = 16 * 1024 * 1024;
      final ready = Completer<void>(), closed = Completer<void>();
      final stream = StreamController<Uint8List>(
        onListen: ready.complete,
        onCancel: closed.complete,
      );
      final adapter = Adapter((r) {
        if (r.uri.path == '/cancel') return ResponseBody(stream.stream, 200);
        return ResponseBody(
          Stream.fromIterable([
            Uint8List.fromList([255, 216]),
            Uint8List(limit - 2)..first = 255,
          ]),
          200,
          headers: {
            'content-length': ['$limit'],
          },
        );
      });
      final images = JavdbImages(dio: Dio()..httpClientAdapter = adapter);
      addTearDown(images.close);
      addTearDown(() => stream.close());
      final uri = Uri.parse('https://c0.jdbstatic.com/exact.jpg');
      final result = await images.fetch(uri);
      expect(result.length, limit);
      expect(result.take(3), [255, 216, 255]);
      final token = CancelToken();
      final request = images.fetch(uri.resolve('/cancel'), cancelToken: token);
      await ready.future;
      token.cancel();
      await expectLater(request, throwsA(isA<JavdbFailure>()));
      await closed.future;
    },
  );

  test(
    'image transport strips inherited secrets and does not follow redirects',
    () async {
      final adapter = Adapter(
        (_) => ResponseBody.fromBytes([255, 216, 255, 224], 200),
      );
      final images = JavdbImages(
        dio: Dio(
          BaseOptions(
            headers: {
              'Authorization': 'fixture-token',
              'Cookie': 'fixture-cookie',
              'jdsignature': 'fixture-signature',
              'X-JD-Device': 'fixture-device',
              'X-JD-Ts': '123',
              'X-JD-Nonce': 'fixture-nonce',
              'X-JD-Sign': 'fixture-signature-v2',
              'X-JD-Key': 'fixture-key',
            },
          ),
        )..httpClientAdapter = adapter,
      );
      addTearDown(images.close);
      await images.fetch(Uri.parse('https://tp.mllsh.com/fixture.jpg'));
      final keys = adapter.calls.single.headers.keys.map(
        (k) => k.toLowerCase(),
      );
      expect(keys, isNot(contains('authorization')));
      expect(keys, isNot(contains('cookie')));
      expect(keys, isNot(contains('jdsignature')));
      expect(keys.where((key) => key.startsWith('x-jd-')), isEmpty);
      await expectLater(
        images.fetch(Uri.parse('https://other.example/image.jpg')),
        throwsA(isA<JavdbFailure>()),
      );
      expect(adapter.calls, hasLength(1));
    },
  );
}
