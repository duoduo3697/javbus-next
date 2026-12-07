import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'support.dart';

String fixture(String name) =>
    File('test/fixtures/javbus/$name.html').readAsStringSync();
JavbusPage page(String body, {String path = '/', int status = 200}) =>
    JavbusPage(Uri.parse('$javbusOrigin$path'), status, html.parse(body));

class FixtureAdapter implements HttpClientAdapter {
  FixtureAdapter(this.respond);
  final ResponseBody Function(RequestOptions) respond;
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

ResponseBody body(
  String html, {
  int status = 200,
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(
  html,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/html; charset=utf-8'],
    ...headers,
  },
);
JavbusClient client(FixtureAdapter adapter) =>
    JavbusClient(dio: Dio()..httpClientAdapter = adapter);

void main() {
  test('detail and persisted favorites retain the listing poster independently of the original cover', () async {
    final store = MemoryStore();
    final adapter = FixtureAdapter(
      (options) =>
          body(fixture(options.uri.path == '/DEMO-001' ? 'detail' : 'list')),
    );
    final transport = client(adapter);
    addTearDown(transport.close);
    final repository = JavbusCatalogRepository(store, client: transport);
    final listing = await repository.fetch(
      const FeedQuery(ContentKind.movie),
      0,
    );
    final poster = listing.items.first.coverUrl;
    await store.replaceFavorites(ContentKind.movie, [
      listing.items.first,
    ], owner: 'javbus:guest');
    final detail = (await repository.load(listing.items.first.id))!;
    expect(detail.coverUrl, poster);
    expect(detail.movieInfo!.fullCoverUrl, isNot(poster));
    expect(detail.movieInfo!.fullCoverUrl, endsWith('/pics/cover/demo.jpg'));
    await store.visit(detail.id, 'movie', summary: detail);
    expect((await repository.summary(detail.id))!.coverUrl, poster);
    final reopened = JavbusCatalogRepository(store, client: transport);
    expect((await reopened.summary(detail.id))!.coverUrl, poster);
    final refreshed = await repository.fetch(
      const FeedQuery(ContentKind.movie),
      0,
    );
    await store.replaceFavorites(
      ContentKind.movie,
      refreshed.items,
      owner: 'javbus:guest',
    );
    expect((await reopened.summary(detail.id))!.coverUrl, poster);
  });
  test('unavailable DMM originals stop at the placeholder redirect', () async {
    final adapter = FixtureAdapter(
      (_) => body(
        '',
        status: 302,
        headers: {
          'location': [
            'https://pics.dmm.com/mono/movie/n/now_printing/now_printing.jpg',
          ],
        },
      ),
    );
    final transport = client(adapter);
    addTearDown(transport.close);
    await expectLater(
      transport.media(
        Uri.parse('https://pics.dmm.co.jp/digital/video/fictional/sample.jpg'),
        referer: Uri.parse('$javbusOrigin/DEMO-001'),
      ),
      throwsA(isA<CatalogFailure>()),
    );
    expect(adapter.calls, hasLength(1));
  });
  test('invalid and retired demo IDs never resolve to fictional content or make network requests', () async {
    final adapter = FixtureAdapter(
      (_) => throw StateError('unexpected request'),
    );
    final repo = JavbusCatalogRepository(
      MemoryStore(),
      client: client(adapter),
    );
    expect(await repo.load('movie-0'), isNull);
    expect(await repo.summary('post-0'), isNull);
    await expectLater(
      repo.fetch(const FeedQuery(ContentKind.post), 0),
      throwsA(isA<CatalogFailure>()),
    );
    await expectLater(
      repo.fetch(const FeedQuery(ContentKind.movie, filter: 'actress-0'), 0),
      throwsA(isA<CatalogFailure>()),
    );
    expect(adapter.calls, isEmpty);
  });

  test('listing normalizes IDs, decodes text, keeps missing image and follows actual next URL', () {
    final result = JavbusParser.listing(
      page(fixture('list')),
      0,
      search: false,
    );
    expect(result.items.map((e) => e.id), [
      'javbus:movie:DEMO-001',
      'javbus:movie:DEMO-002',
    ]);
    expect(result.items.first.title, '日落之后 & 来信');
    expect(
      result.items.first.coverUrl,
      '$javbusOrigin/pics/thumb/demo-001.jpg',
    );
    expect(result.items.last.coverUrl, isNull);
    expect(result.nextPage, 1);
    expect(result.nextUrl.toString(), '$javbusOrigin/page/7');
    final last = JavbusParser.listing(
      page(
        fixture('list').replaceAll('<a id="next" href="/page/7">下一页</a>', ''),
      ),
      1,
      search: false,
    );
    expect(last.nextPage, isNull);
    expect(last.nextUrl, isNull);
  });
  test('search empty 404 differs from arbitrary 404, unknown HTML and unsafe next page', () {
    final empty = JavbusParser.listing(
      page('<h4>沒有您要的結果！</h4>', path: '/search/fixture', status: 404),
      0,
      search: true,
    );
    expect(empty.items, isEmpty);
    for (final sample in [
      page('<h1>Missing page</h1>', status: 404),
      page('<title>404 Not Found</title>', status: 404),
      page('<h1>找不到页面</h1>', status: 404),
      page('<p>unexpected html</p>'),
    ]) {
      expect(
        () => JavbusParser.listing(sample, 0, search: true),
        throwsA(isA<CatalogFailure>()),
      );
    }
    expect(
      () => JavbusParser.listing(
        page(
          fixture('list').replaceAll('/page/7', 'https://other.example/page/7'),
        ),
        0,
        search: false,
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('detail reads named fields, multiple performers and safe image links, with missing fields', () {
    final detail = JavbusParser.detail(
      page(fixture('detail'), path: '/DEMO-001'),
      'javbus:movie:DEMO-001',
    );
    expect(detail.movieInfo!.fields, {
      '识别码': 'DEMO-001',
      '发行日期': '2026-01-01',
      '时长': '120 分鐘',
      '制作商': '虚构工作室',
    });
    expect(detail.movieInfo!.performers, ['林间', '夏禾']);
    expect(detail.tags, ['剧情']);
    expect(
      detail.movieInfo!.images.single.fullSize,
      'https://images.example.test/full.jpg',
    );
    expect(
      () => JavbusParser.detail(
        page(fixture('detail'), path: '/DEMO-002'),
        'javbus:movie:DEMO-001',
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('transport recognizes verification, login and rate limits instead of successful empty data', () async {
    for (final sample in [
      body('<div id="ageVerify"></div>'),
      body('<form id="challenge-form"></form>'),
      body('<form id="loginform"></form>'),
      body('slow down', status: 429),
    ]) {
      final transport = client(FixtureAdapter((_) => sample));
      await expectLater(
        transport.get(Uri.parse('$javbusOrigin/')),
        throwsA(isA<CatalogFailure>()),
      );
      transport.close();
    }
  });
  test('redirect cookies stay scoped and cross-origin redirects never receive requests', () async {
    final adapter = FixtureAdapter(
      (request) => request.uri.path == '/'
          ? body(
              '',
              status: 302,
              headers: {
                'location': ['/page/2'],
                'set-cookie': ['guest_fixture=value; Path=/; Secure; HttpOnly'],
              },
            )
          : body(fixture('list')),
    );
    final transport = client(adapter);
    await transport.get(Uri.parse('$javbusOrigin/'));
    expect(adapter.calls[0].headers.containsKey('cookie'), isFalse);
    expect(adapter.calls[1].headers['cookie'], 'guest_fixture=value');
    transport.close();
    final unsafe = FixtureAdapter(
      (_) => body(
        '',
        status: 302,
        headers: {
          'location': ['https://other.example/'],
        },
      ),
    );
    final blocked = client(unsafe);
    await expectLater(
      blocked.get(Uri.parse('$javbusOrigin/')),
      throwsA(isA<CatalogFailure>()),
    );
    expect(unsafe.calls, hasLength(1));
    blocked.close();
  });
  test('repository encodes search, carries server page URLs and never falls back to mock on failure', () async {
    final adapter = FixtureAdapter(
      (request) => body(
        request.uri.path.endsWith('/7')
            ? fixture('list')
                  .replaceAll('<a id="next" href="/page/7">下一页</a>', '')
            : fixture('list').replaceAll('/page/7', '/search/fixture/7'),
      ),
    );
    final repository = JavbusCatalogRepository(
      MemoryStore(),
      client: client(adapter),
    );
    const query = FeedQuery(ContentKind.movie, keyword: '测试 A&B');
    final first = await repository.fetch(query, 0);
    expect(
      adapter.calls.first.uri.toString(),
      contains(Uri.encodeComponent('测试+A&B')),
    );
    await repository.fetch(query, 1, pageUrl: first.nextUrl);
    expect(adapter.calls.last.uri.toString(), '$javbusOrigin/search/fixture/7');
    repository.client.close();
    final failed = JavbusCatalogRepository(
      MemoryStore(),
      client: client(FixtureAdapter((_) => body('unavailable', status: 503))),
    );
    await expectLater(
      failed.fetch(const FeedQuery(ContentKind.movie), 0),
      throwsA(isA<CatalogFailure>()),
    );
    failed.client.close();
  });
  test('saved real guest summaries survive repository recreation without network or mock-account mixing', () async {
    final store = MemoryStore();
    final transport = client(FixtureAdapter((_) => body(fixture('detail'))));
    final repository = JavbusCatalogRepository(store, client: transport);
    final item = await repository.load('javbus:movie:DEMO-001');
    await store.setFavorite(
      item!.id,
      true,
      owner: 'javbus:guest',
      summary: item,
    );
    await store.visit(item.id, 'movie', summary: item);
    final offlineAdapter = FixtureAdapter((_) => body('offline', status: 503));
    final reopened = JavbusCatalogRepository(
      store,
      client: client(offlineAdapter),
    );
    final summary = await reopened.summary(item.id);
    expect(summary!.title, item.title);
    expect(offlineAdapter.calls, isEmpty);
    expect(await store.favorites(owner: 'mock:guest'), isEmpty);
    expect(await store.favorites(owner: 'javbus:guest'), {item.id});
    expect(await store.history('movie'), [item.id]);
    await expectLater(reopened.load(item.id), throwsA(isA<CatalogFailure>()));
    transport.close();
    reopened.client.close();
  });
}
