import 'support/javdb_device_store.dart';

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/javdb/javdb_client.dart';
import 'package:jnext/features/javdb/javdb_models.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/javdb/supplement_session.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/features/javdb/supplement_favorites.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_test.dart' show MemorySession;
import 'javdb_test.dart' show Adapter, jsonBody, captchaData, device, hash;
import 'support.dart';

class SupplementSite {
  bool denied = false,
      offline = false,
      ambiguousWrite = false,
      failSavedPage = false;
  String user = '101';
  Map<String, dynamic>? review;
  Completer<ResponseBody>? delayed;
  late final adapter = Adapter(respond);

  Map<String, dynamic> movie([String id = 'sample']) => {
    'id': id,
    'number': id == 'other' ? 'FC2-7654321' : 'FC2-1234567',
    'type': 3,
    'title': '虚构影片',
    'thumb_url': 'https://tp.mllsh.com/thumb.jpg',
    'cover_url': 'https://tp.mllsh.com/cover.jpg',
    'release_date': '2026-12-01',
    'duration': 90,
    'tags': [
      {'id': 'tag', 'name': '虚构类型'},
    ],
    'review': review,
    'actors': [
      {'id': 'person', 'name': '虚构演员'},
    ],
    'maker_id': 'maker',
    'maker_name': '虚构制作商',
    'preview_images': [
      {
        'thumb_url': 'https://tp.mllsh.com/t.jpg',
        'large_url': 'https://tp.mllsh.com/l.jpg',
      },
    ],
    'relative_movies': [
      {
        'id': 'other',
        'number': 'FC2-7654321',
        'thumb_url': 'https://tp.mllsh.com/o.jpg',
      },
      {'id': 'sample', 'number': 'FC2-1234567'},
      {'id': 'bad', 'number': 'OTHER-001'},
    ],
  };

  FutureOr<ResponseBody> respond(RequestOptions r) {
    final path = r.uri.path;
    if (path.endsWith('/auth/captcha')) {
      return jsonBody({
        ...captchaData(),
        'image': base64Encode(
          base64Decode(
            'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
          ),
        ),
      });
    }
    if (path == '/api/v1/sessions') return jsonBody({'token': 'fixture-$user'});
    if (denied) {
      return jsonBody(null, success: 0, action: 'JWTVerificationError');
    }
    if (offline) {
      throw DioException(
        requestOptions: r,
        type: DioExceptionType.connectionError,
      );
    }
    if (path == '/api/v1/users') {
      return jsonBody({
        'user': {'id': int.parse(user), 'username': '虚构账号$user'},
      });
    }
    if (path == '/api/v1/rankings') return jsonBody({'movies': []});
    if (path == '/api/v2/tags') {
      return jsonBody({
        'tags': [
          {
            'category_id': 'main',
            'category': '基本',
            'tags': [
              {'id': 'p', 'name': '可播放'},
              {'id': 'm', 'name': '可下载'},
              {'id': 'c', 'name': '含字幕'},
              {'id': 's', 'name': '单体影片'},
              {'id': 'i', 'name': '含预览图'},
            ],
          },
          {
            'category_id': 'year',
            'category': '年份',
            'tags': [
              {'id': '2025', 'name': '2025'},
              {'id': '2026', 'name': '2026'},
            ],
          },
          {
            'category_id': 'month',
            'category': '月份',
            'tags': [
              {'id': '1', 'name': '1'},
              {'id': '12', 'name': '12'},
            ],
          },
          {
            'category_id': r.uri.queryParameters['type'] == '4'
                ? 'subject'
                : 'tag',
            'category': '标签',
            'tags': [
              {'id': '42', 'name': '虚构标签'},
              {'id': '43', 'name': '虚构标签二'},
            ],
          },
          {
            'category_id': 'duration',
            'category': '时长',
            'tags': [
              {'id': 'lt-45', 'name': '45分钟以内'},
            ],
          },
        ],
      });
    }
    if (path == '/api/v2/users/review_movies') {
      final page = int.parse(r.uri.queryParameters['page']!);
      if (page == 2 && failSavedPage) {
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        );
      }
      return jsonBody({
        'movies': page == 1 && review != null ? [movie()] : [],
      });
    }
    if (path == '/api/v1/movies/tags' || path == '/api/v2/search') {
      if (delayed != null) return delayed!.future;
      final page = int.parse(r.uri.queryParameters['page']!);
      return jsonBody({
        'movies': page <= 2 ? [movie(page == 1 ? 'sample' : 'other')] : [],
        'current_page': page,
      });
    }
    if (path.startsWith('/api/v4/movies/')) {
      return jsonBody({'movie': movie(path.split('/').last)});
    }
    if (path.endsWith('/magnets')) {
      return jsonBody({
        'magnets': [
          {
            'hash': hash,
            'name': '虚构资源',
            'size': '1 GB',
            'created_at': '2026-12-01',
            'hd': true,
            'cnsub': false,
          },
        ],
      });
    }
    if (path.endsWith('/reviews') && r.method == 'POST') {
      review = {
        'id': '987654321012345678',
        'status': 'want_watch',
        'score': 0,
        'content': '',
      };
      return ambiguousWrite
          ? jsonBody(null, status: 503)
          : jsonBody({'review': review});
    }
    if (path.contains('/reviews/') && r.method == 'DELETE') {
      review = null;
      return jsonBody({});
    }
    throw StateError('Unexpected protocol request: ${r.method} $path');
  }
}

Future<({SupplementSession session, SupplementSite site, MemorySession store})>
supplement({bool restore = true, SupplementSite? fixture}) async {
  final site = fixture ?? SupplementSite();
  final store = MemorySession();
  if (restore) {
    store.value = JavdbSession(
      token: 'fixture-token',
      deviceUuid: device,
    ).encode();
  }
  final session = SupplementSession(
    store: store,
    createClient: (id) => JavdbClient(
      deviceUuid: id,
      deviceStore: FixtureJavdbDeviceStore(),
      authDeviceInfo: fixtureAuthDeviceInfo,
      dio: Dio()..httpClientAdapter = site.adapter,
    ),
  );
  addTearDown(session.dispose);
  await session.initialize();
  return (session: session, site: site, store: store);
}

class _SummaryReads extends MemoryStore {
  int reads = 0;
  @override
  Future<Map<String, String>> readRecords(Iterable<String> keys) {
    reads++;
    return super.readRecords(keys);
  }
}

class _DelayedMovie extends SupplementSite {
  final started = Completer<void>();
  final response = Completer<ResponseBody>();
  int reads = 0;

  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (r.uri.path == '/api/v4/movies/sample' && ++reads == 1) {
      started.complete();
      return response.future;
    }
    return super.respond(r);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('concurrent movie classification, detail and review share one D08 until completion', () async {
    final site = _DelayedMovie();
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(
      TestCatalogRepository(),
      f.session,
      MemoryStore(),
    );
    addTearDown(repo.dispose);
    const id = 'javdb:movie:sample';
    final classification = repo.classifyMovie('sample');
    await site.started.future;
    final detail = repo.load(id);
    final status = repo.review(id);
    final other = await repo.load('javdb:movie:other');
    expect(other!.id, 'javdb:movie:other');
    site.response.complete(jsonBody({'movie': site.movie()}));
    expect((await classification)['type'], 3);
    expect((await detail)!.movieInfo, isNotNull);
    expect(await status, isNull);
    expect(site.reads, 1);
    await repo.refreshDetail(id);
    expect(site.reads, 2);
  });

  test(
    'failed shared D08 is removed and a retry can fetch the movie',
    () async {
      final site = _DelayedMovie();
      final f = await supplement(fixture: site);
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      final requests = Future.wait([
        repo.classifyMovie('sample'),
        repo.classifyMovie('sample'),
      ]);
      await site.started.future;
      site.response.complete(jsonBody(null, status: 503));
      await expectLater(requests, throwsA(isA<CatalogFailure>()));
      expect(site.reads, 1);
      expect((await repo.load('javdb:movie:sample'))!.id, 'javdb:movie:sample');
      expect(site.reads, 2);
    },
  );

  test(
    'fresh checks around a write do not join or regress to an older D08',
    () async {
      final site = _DelayedMovie();
      final f = await supplement(fixture: site);
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      final before = site.movie();
      final item = SupplementCatalog.movie(before);
      final detail = repo.refreshDetail(item.id);
      await site.started.future;
      await repo.setWanted(item, true).timeout(const Duration(seconds: 3));
      expect(site.reads, 3);
      site.response.complete(jsonBody({'movie': before}));
      expect((await detail)!.id, item.id);
      expect((await repo.review(item.id))?['status'], 'want_watch');
      expect(site.adapter.calls.where((r) => r.method == 'POST'), hasLength(1));
    },
  );

  test(
    'a cold supplementary detail checks the local classification once',
    () async {
      final f = await supplement();
      final store = _SummaryReads();
      final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
      addTearDown(repo.dispose);
      expect((await repo.load('javdb:movie:sample'))!.movieInfo, isNotNull);
      expect(store.reads, 1);
    },
  );

  test(
    'a late D08 cannot supply a different account or override its review',
    () async {
      final site = _DelayedMovie();
      final f = await supplement(fixture: site);
      final repo = SupplementCatalog(
        TestCatalogRepository(),
        f.session,
        MemoryStore(),
      );
      addTearDown(repo.dispose);
      const id = 'javdb:movie:sample';
      final saved = f.store.value;
      final first = expectLater(
        repo.load(id),
        throwsA(isA<CatalogAccessFailure>()),
      );
      await site.started.future;
      final old = site.movie();
      await f.session.logout();
      site.user = '202';
      site.review = {'id': '7', 'status': 'want_watch'};
      f.store.value = saved;
      await f.session.initialize();
      expect(f.session.owner, 'javdb:user:202');
      final current = await repo.review(id).timeout(const Duration(seconds: 3));
      expect(current?['status'], 'want_watch');
      site.response.complete(jsonBody({'movie': old}));
      await first;
      expect(await repo.review(id), current);
      expect(site.reads, 2);
    },
  );

  test(
    'saved token remains unavailable until the user identity is verified',
    () async {
      final f = await supplement(restore: false);
      expect(f.session.available, false);
      expect(f.site.adapter.calls, isEmpty);
      final challenge = await f.session.captcha();
      await f.session.login(
        username: 'fixture-user',
        password: 'fixture-secret',
        challenge: challenge,
        answer: 'abc',
      );
      expect(f.session.available, true);
      expect(f.session.owner, 'javdb:user:101');
      expect(f.store.value, isNot(contains('fixture-secret')));
      expect(JavdbSession.decode(f.store.value!).token, 'fixture-101');
    },
  );

  test('network errors preserve a verified session; explicit denial removes availability', () async {
    final f = await supplement();
    expect(f.session.available, true);
    f.site.offline = true;
    await expectLater(
      f.session.read((api) => api.browse()),
      throwsA(isA<CatalogNetworkFailure>()),
    );
    expect(f.session.available, true);
    f.site.offline = false;
    f.site.denied = true;
    await expectLater(
      f.session.read((api) => api.browse()),
      throwsA(isA<CatalogAccessFailure>()),
    );
    expect(f.session.available, false);
    expect(f.store.value, isNotNull);
    f.site.denied = false;
    await f.session.verify();
    expect(f.session.available, true);
  });

  test('logout discards in-flight account data and clears only its own secure store', () async {
    final f = await supplement();
    f.site.delayed = Completer<ResponseBody>();
    final pending = f.session.read((api) => api.browse());
    final rejected = expectLater(pending, throwsA(isA<CatalogAccessFailure>()));
    await f.session.logout();
    f.site.delayed!.complete(
      jsonBody({
        'movies': [f.site.movie()],
      }),
    );
    await rejected;
    expect(f.store.value, isNull);
    expect(f.session.available, false);
    expect(f.session.owner, isNull);
  });

  test(
    'failed secure-store logout is reported and remains retryable',
    () async {
      final f = await supplement();
      f.store.fail = true;
      await expectLater(f.session.logout(), throwsStateError);
      expect(f.session.available, true);
      expect(f.session.canRestore, true);
      f.store.fail = false;
      await f.session.logout();
      expect(f.store.value, isNull);
    },
  );

  test('FC2 mapping uses existing card/detail fields without scores or invented metadata', () async {
    final f = await supplement();
    final item = SupplementCatalog.movie(f.site.movie(), detail: true);
    expect(item.id, 'javdb:movie:sample');
    expect(item.movieCode, 'FC2-1234567');
    expect(item.movieInfo!.fields, {
      '识别码': 'FC2-1234567',
      '发行日期': '2026-12-01',
      '时长': '90 分钟',
      '制作商': '虚构制作商',
    });
    expect(item.movieInfo!.fields.containsKey('评分'), false);
    expect(item.movieInfo!.images, hasLength(1));
    expect(item.movieInfo!.relatedMovies!.map((m) => m.id), [
      'javdb:movie:other',
    ]);
    expect(item.movieInfo!.relatedMovies!.single.title, 'FC2-7654321');
    expect(item.movieInfo!.actresses.single.id, 'javdb:actress:person');
    final sparse = SupplementCatalog.movie({
      'id': 'sparse',
      'number': 'FC2-1234',
    }, detail: true);
    expect(sparse.movieInfo!.actresses, isEmpty);
    expect(sparse.movieInfo!.vendors, isEmpty);
    expect(sparse.movieInfo!.fields, {'识别码': 'FC2-1234'});
  });

  test('catalog pages translate zero-based UI pagination, preserve filters, and stop on empty page', () async {
    final f = await supplement();
    final store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    const q = FeedQuery(
      ContentKind.movie,
      movieSource: MovieSource.fc2,
      movieRange: MovieRange.magnet,
    );
    expect((await repo.fetch(q, 0)).nextPage, 1);
    expect((await repo.fetch(q, 1)).items.single.id, 'javdb:movie:other');
    expect((await repo.fetch(q, 2)).nextPage, isNull);
    final calls = f.site.adapter.calls.where(
      (r) => r.uri.path == '/api/v1/movies/tags',
    );
    expect(
      calls.every((r) => r.uri.queryParameters['filter_by'] == '3:t:m::::'),
      true,
    );
    await repo.fetch(
      const FeedQuery(
        ContentKind.movie,
        movieSource: MovieSource.fc2,
        keyword: 'FC2-PPV-1234567',
        movieRange: MovieRange.magnet,
      ),
      0,
    );
    final query = f.site.adapter.calls.last.uri.queryParameters;
    expect(query['movie_filter_by'], 'magnets');
    expect(query['movie_type'], '3');
    expect(query['q'], 'FC2-1234567');
    expect(
      (await repo.fetchResources((await repo.load('javdb:movie:sample'))!))
          .single
          .tags,
      ['高清'],
    );
    await f.session.logout();
    await expectLater(
      repo.load('javdb:movie:sample'),
      throwsA(isA<CatalogAccessFailure>()),
    );
  });

  test('history summaries stay local and unavailable supplementary records remain hidden', () async {
    final f = await supplement();
    final store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final item = SupplementCatalog.movie(f.site.movie());
    await store.visit(item.id, 'movie', summary: item);
    expect((await repo.summary(item.id))!.title, item.title);
    expect(
      f.site.adapter.calls.where((r) => r.uri.path.startsWith('/api/v4/')),
      isEmpty,
    );
    await f.session.logout();
    expect(await repo.summary(item.id), isNull);
    expect(await store.history('movie'), [item.id]);
  });

  test('want/unwant writes are single-shot, read back, protected, and stored under the supplementary owner', () async {
    final f = await supplement();
    final store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final item = SupplementCatalog.movie(f.site.movie());
    f.site.ambiguousWrite = true;
    await repo.setWanted(item, true);
    expect(await store.favorites(owner: 'javdb:user:101'), [item.id]);
    expect(await store.favorites(owner: 'javbus:user:101'), isEmpty);
    expect(f.site.adapter.calls.where((r) => r.method == 'POST'), hasLength(1));
    await repo.setWanted(item, false);
    expect(f.site.review, isNull);
    expect(
      f.site.adapter.calls
          .where((r) => r.method == 'DELETE')
          .single
          .uri
          .path
          .endsWith('/987654321012345678'),
      true,
    );
    f.site.review = {
      'id': 1,
      'status': 'watched',
      'score': 4,
      'content': '虚构评价',
    };
    await expectLater(
      repo.setWanted(item, false),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      f.site.adapter.calls.where((r) => r.method == 'DELETE'),
      hasLength(1),
    );
  });

  test('manual supplementary sync is isolated and failed pagination never replaces saved favorites', () async {
    final f = await supplement(), store = MemoryStore();
    final repo = SupplementCatalog(TestCatalogRepository(), f.session, store);
    addTearDown(repo.dispose);
    final old = SupplementCatalog.movie({
      ...f.site.movie(),
      'id': 'old',
      'number': 'FC2-1111111',
    });
    await store.setFavorite(
      old.id,
      true,
      owner: 'javdb:user:101',
      summary: old,
    );
    final c = ProviderContainer(
      overrides: [
        supplementSessionProvider.overrideWithValue(f.session),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(c.dispose);
    expect((await c.read(supplementSavedProvider.future)).single.id, old.id);
    f.site.review = {
      'id': 1,
      'status': 'want_watch',
      'score': 0,
      'content': '',
    };
    f.site.failSavedPage = true;
    await expectLater(
      c.read(supplementSavedProvider.notifier).refresh(),
      throwsA(isA<CatalogNetworkFailure>()),
    );
    expect(await store.favorites(owner: 'javdb:user:101'), [old.id]);
    f.site.failSavedPage = false;
    await c.read(supplementSavedProvider.notifier).refresh();
    expect(await store.favorites(owner: 'javdb:user:101'), [
      'javdb:movie:sample',
    ]);
    await f.session.logout();
    expect(await c.read(supplementSavedProvider.future), isEmpty);
    expect(await store.favorites(owner: 'javdb:user:101'), [
      'javdb:movie:sample',
    ]);
  });

  test('missing identities cannot turn into a literal null route', () {
    expect(
      () => SupplementCatalog.movie({'number': 'FC2-1234'}),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      () => SupplementCatalog.actor({'name': '虚构演员'}),
      throwsA(isA<CatalogFailure>()),
    );
  });

  test('availability resets the effective source while preserving separate resource preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final f = await supplement();
    final c = ProviderContainer(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        supplementSessionProvider.overrideWithValue(f.session),
      ],
    );
    addTearDown(c.dispose);
    final subscription = c.listen(librarySourceProvider, (_, _) {});
    addTearDown(subscription.close);
    await c.read(movieRangeProvider.notifier).select(MovieRange.magnet);
    await c.read(fc2MovieRangeProvider.notifier).select(MovieRange.all);
    await c.read(librarySourceProvider.notifier).select(MovieSource.fc2);
    expect(c.read(librarySourceProvider), MovieSource.fc2);
    await f.session.logout();
    expect(c.read(librarySourceProvider), MovieSource.regular);
    expect(c.read(movieRangeProvider), MovieRange.magnet);
    expect(c.read(fc2MovieRangeProvider), MovieRange.all);
  });
}
