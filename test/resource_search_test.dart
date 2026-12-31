import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'javbus_test.dart' show FixtureAdapter, body;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/resource_search/resource_search_models.dart';
import 'package:jnext/features/resource_search/resource_search_parser.dart';
import 'package:jnext/features/resource_search/resource_search_controller.dart';
import 'package:jnext/features/resource_search/resource_search_repository.dart';
import 'package:jnext/shared/data/catalog.dart';

const link =
    'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Demo&tr=https%3A%2F%2Ft.example.test%2Fa&tr=udp%3A%2F%2Ft.example.test%3A80';
CatalogItem film({
  String code = 'DEMO-001',
  String title = 'DEMO-001 虚构影片标题',
}) => CatalogItem(
  id: 'javbus:movie:$code',
  kind: ContentKind.movie,
  title: title,
  movieCode: code,
  subtitle: '',
  body: '',
);
ResourceCandidate candidate(
  ResourceSite site, {
  String title = 'DEMO-001 sample',
  String id = 'one',
  List<String> files = const [],
  String? magnet = link,
}) => ResourceCandidate(
  site: site,
  id: id,
  title: title,
  files: files,
  magnet: magnet,
  detail: site.origin.resolve('/detail/$id'),
);

class SearchStub extends ResourceSearchRepository {
  final calls = <(ResourceSite, Uri)>[];
  final resolutions = <String>[];
  Future<ResourceSearchPage> Function(ResourceSite, Uri) respond = (
    s,
    u,
  ) async => const ResourceSearchPage([], explicitEmpty: true);
  Future<String> Function(ResourceCandidate) detail = (c) async =>
      c.magnet ?? link;
  @override
  Future<Uri> searchUri(
    ResourceSite site,
    String query,
    CancelToken cancel, {
    bool broad = false,
  }) async => site.origin.replace(queryParameters: {'q': query});
  @override
  Future<ResourceSearchPage> search(
    ResourceSite site,
    Uri uri,
    CancelToken cancel,
  ) {
    calls.add((site, uri));
    return respond(site, uri);
  }

  @override
  Future<String> resolve(
    ResourceCandidate item,
    Uri referer,
    CancelToken cancel,
  ) {
    resolutions.add(item.id);
    return detail(item);
  }
}

void main() {
  test(
    'resource order is reused until new results or a relevance promotion',
    () async {
      final repo = SearchStub();
      final next = ResourceSite.magnet.origin.resolve('/page2');
      repo.respond = (site, uri) async {
        if (site != ResourceSite.magnet) {
          return const ResourceSearchPage([], explicitEmpty: true);
        }
        if (uri == next) {
          return ResourceSearchPage([candidate(site, id: 'promoted')]);
        }
        return ResourceSearchPage([
          candidate(site, id: 'pack', title: '合集 DEMO-001 OTHER-002'),
          candidate(
            site,
            id: 'single',
            magnet: link.replaceFirst('0123', 'abcd'),
          ),
        ], next: next);
      };
      final controller = ResourceSearchController(repo, film());
      addTearDown(controller.dispose);
      final empty = controller.results;
      await controller.start();
      final first = controller.visibleResults;
      expect(first, isNot(same(empty)));
      expect(first.map((e) => e.records.first.id), ['single', 'pack']);
      expect(controller.results, same(first));
      expect(first.clear, throwsUnsupportedError);
      await controller.more();
      final second = controller.visibleResults;
      expect(second, isNot(same(first)));
      expect(second.map((e) => e.records.first.id), ['pack', 'single']);
      expect(second.first.records.map((e) => e.id), ['pack', 'promoted']);
      expect(controller.visibleResults, same(second));
    },
  );

  test('two detail reads at most, stable order, one read per ID', () async {
    var active = 0, peak = 0;
    final repo = SearchStub()
      ..respond = (s, u) async => s == ResourceSite.magnet
          ? ResourceSearchPage([
              for (final id in ['1', '2', '1', '3', '4'])
                candidate(s, id: id, magnet: null),
            ])
          : const ResourceSearchPage([], explicitEmpty: true);
    repo.detail = (c) async {
      active++;
      if (active > peak) peak = active;
      await Future<void>.delayed(Duration(milliseconds: c.id == '1' ? 15 : 1));
      active--;
      return 'magnet:?xt=urn:btih:${c.id.padLeft(40, '0')}';
    };
    final controller = ResourceSearchController(repo, film());
    addTearDown(controller.dispose);
    await controller.start();
    expect(repo.resolutions, ['1', '2', '3', '4']);
    expect(
      controller.results.map((r) => r.records.single.id),
      repo.resolutions,
    );
    expect(peak, 2);
  });

  test('magnet only accepts an adjacent same-query page link', () {
    final site = ResourceSite.magnet;
    final first = site.origin.resolve('/search?q=DEMO-001&sort=relevance');
    Uri? next(String path) => ResourceSearchParser.parse(
      site,
      first,
      '''<form action="/search"><input name="q"></form>
<table class="file-list"><tr><td class="result-title"><a href="/!Ab12">DEMO-001</a></td></tr></table>
<a href="$path">Next</a>''',
    ).next;
    for (final link in [
      '$first&page=3',
      '$first&p=2',
      '$first&page=2&extra=1',
      '$first&page=2&page=2',
      'https://example.org/search?q=DEMO-001&sort=relevance&page=2',
      '/search?q=OTHER&sort=relevance&page=2',
    ]) {
      expect(next(link), isNull, reason: link);
    }
    expect(next('$first&page=2'), Uri.parse('$first&page=2'));
  });

  group('matching and bounded spelling expansion', () {
    test('normalizes separators and width but preserves leading zeros and word boundaries', () {
      final q = ResourceQuery(film());
      for (final value in ['demo001', 'ＤＥＭＯ－００１', '[DEMO 001] sample']) {
        expect(
          q.match(candidate(ResourceSite.u9, title: value)),
          ResourceMatch.exact,
        );
      }
      for (final value in [
        'DEMO-0010',
        'XDEMO-001',
        'DEMO-01',
        'OTHER-001',
        'irrelevant',
      ]) {
        expect(q.match(candidate(ResourceSite.u9, title: value)), isNull);
      }
      expect(q.initialQueries, ['DEMO-001', 'DEMO001', 'DEMO 001']);
    });
    test('FC2 variants use complete numeric identity', () {
      final q = ResourceQuery(film(code: 'FC2-PPV-1234567'));
      for (final value in ['FC2 PPV 1234567', 'FC2-1234567', 'FC2PPV1234567']) {
        expect(
          q.match(candidate(ResourceSite.kitty, title: value)),
          ResourceMatch.exact,
        );
      }
      expect(
        q.match(candidate(ResourceSite.kitty, title: 'FC2-12345678')),
        isNull,
      );
      expect(q.initialQueries.length, 3);
    });
    test('file identity and packs are labelled as containing the target', () {
      final q = ResourceQuery(film());
      expect(
        q.match(candidate(ResourceSite.kitty, title: '合集 DEMO-001 OTHER-002')),
        ResourceMatch.collection,
      );
      expect(
        q.match(
          candidate(
            ResourceSite.kitty,
            title: 'Archive',
            files: ['DEMO-001.mp4'],
          ),
        ),
        ResourceMatch.collection,
      );
      expect(
        q.match(
          candidate(
            ResourceSite.kitty,
            title: 'Archive',
            files: ['DEMO-0010.mp4'],
          ),
        ),
        isNull,
      );
    });
    test('title matching is weaker, requires meaningful text, rejects conflicting codes', () {
      final q = ResourceQuery(film());
      expect(
        q.match(candidate(ResourceSite.u3, title: '虚构影片标题 [1080]')),
        ResourceMatch.title,
      );
      expect(
        q.match(candidate(ResourceSite.u3, title: 'OTHER-002 虚构影片标题')),
        isNull,
      );
      expect(
        ResourceQuery(film(title: 'DEMO-001'))
            .match(candidate(ResourceSite.u9, title: 'anything')),
        isNull,
      );
    });
  });
  group('site parsers', () {
    test(
      'magnet title mark and actual next link, never guessed page parameter',
      () {
        final site = ResourceSite.magnet;
        final uri = site.origin.resolve('/search?q=DEMO-001&sort=relevance');
        final page = ResourceSearchParser.parse(
          site,
          uri,
          '''<form action="/search"><input name="q"></form>
      <table class="file-list"><tr><td class="result-title"><a href="/!Ab12"><mark>DEMO-001</mark> sample</a></td>
      <td class="result-meta"><div>1 GB</div><div class="result-date">2026-01-01</div></td></tr></table>
      <a href="/search?q=OTHER-002&sort=relevance&p=2">bad</a>''',
        );
        expect(page.items.single.title, 'DEMO-001 sample');
        expect(page.items.single.size, '1 GB');
        expect(page.next, isNull);
      },
    );
    test('kitty excludes promotion cards and reads textual magnet', () {
      final site = ResourceSite.kitty;
      const hash = '0123456789abcdef0123456789abcdef01234567';
      final page = ResourceSearchParser.parse(
        site,
        site.origin.resolve('/search?key=DEMO-001&match=and'),
        '''
      <input name="key"><div class="search-panel"><a class="list-title" href="https://ads.example.test">DEMO-001</a></div>
      <div class="search-panel"><a class="list-title" href="/bt/$hash">DEMO-001</a>
      <li class="list-file"><span>DEMO-001.mp4</span><span>1GB</span></li>
      <div class="panel-footer"><span class="info-item">1 GB</span><span class="info-item">2</span><span class="info-item">2026-01-01</span></div></div>''',
      );
      expect(page.items.length, 1);
      expect(page.items.single.files, ['DEMO-001.mp4']);
      expect(
        ResourceSearchParser.detailMagnet(
          page.items.single,
          '<div id="detail-magnet-panel"><a id="magnet" href="javascript:void(0)">$link</a></div>',
        ),
        link,
      );
      expect(
        () => ResourceSearchParser.detailMagnet(
          page.items.single,
          '<div id="detail-magnet-panel"><a id="magnet">magnet:?xt=urn:btih:${'a' * 40}</a></div>',
        ),
        throwsA(isA<CatalogFailure>()),
      );
    });
    for (final site in [
      ResourceSite.u9,
      ResourceSite.u3,
      ResourceSite.sukebei,
    ]) {
      test('${site.label} binds fields to rows and preserves full magnets', () {
        final detail = site == ResourceSite.u3
            ? '/view?id=sample'
            : '/view/123';
        final uri = site.origin.replace(queryParameters: {'q': 'DEMO-001'});
        final page = ResourceSearchParser.parse(
          site,
          uri,
          '''<table class="torrent-list"><tbody><tr>
        <td>Video</td><td><a href="$detail#comments">comments</a><a href="$detail">DEMO-001</a></td>
        <td><a href="${link.replaceAll('&', '&amp;')}">link</a></td><td>1 GB</td><td>2026-01-01</td><td>4</td></tr></tbody></table>
        <a href="/?q=DEMO-001&p=2">2</a><a href="https://ads.example.test">AD</a>''',
        );
        expect(page.items.single.magnet, link);
        expect(page.items.single.size, '1 GB');
        expect(page.next?.queryParameters['p'], '2');
        if (site == ResourceSite.sukebei) expect(page.items.single.seeders, 4);
      });
    }
    test(
      'u3 token comes from live script, ignoring obsolete commented assignment',
      () {
        expect(
          ResourceSearchParser.u3Token('''<script>//var nmefafej = "old";
      var nmefafej = "current123";</script>'''),
          'current123',
        );
        expect(
          () => ResourceSearchParser.u3Token('<html>no token</html>'),
          throwsA(isA<CatalogFailure>()),
        );
      },
    );
    test(
      'u3 validates returned page rather than inventing forward progress',
      () {
        expect(
          () => ResourceSearchParser.parse(
            ResourceSite.u3,
            ResourceSite.u3.origin.resolve('/?p=2&search=DEMO-001'),
            '<table></table><script>currentPage: 1, totalPages: 100</script>',
          ),
          throwsA(isA<CatalogFailure>()),
        );
      },
    );
    test(
      'explicit empty, ambiguous empty, structure failure and challenge differ',
      () {
        expect(
          ResourceSearchParser.parse(
            ResourceSite.sukebei,
            ResourceSite.sukebei.origin,
            '<p>No results found</p>',
          ).explicitEmpty,
          isTrue,
        );
        expect(
          ResourceSearchParser.parse(
            ResourceSite.kitty,
            ResourceSite.kitty.origin,
            '<input name="key">',
          ).explicitEmpty,
          isFalse,
        );
        for (final body in [
          '<p>unknown page</p>',
          '<title>Just a moment</title>',
        ]) {
          expect(
            () => ResourceSearchParser.parse(
              ResourceSite.sukebei,
              ResourceSite.sukebei.origin,
              body,
            ),
            throwsA(isA<CatalogFailure>()),
          );
        }
      },
    );
  });
  group('isolated public transport', () {
    testWidgets(
      'a failed source releases the page while its token stays active',
      (tester) async {
        final adapter = FixtureAdapter((_) => body('', status: 403));
        final repo = ResourceSearchRepository(
          dio: Dio()..httpClientAdapter = adapter,
        );
        addTearDown(repo.close);
        final token = CancelToken();
        CatalogFailureKind? failure;
        Future<void> read() async {
          try {
            await repo.read(ResourceSite.u9, ResourceSite.u9.origin, token);
          } on CatalogFailure catch (error) {
            failure = error.kind;
          }
        }

        final pending = read();
        await tester.pump(const Duration(milliseconds: 100));
        expect(failure, CatalogFailureKind.denied);
        expect(token.isCancelled, isFalse);
        await pending;
      },
    );

    test(
      'impossible content length stops a stalled response at headers',
      () async {
        final source = StreamController<Uint8List>();
        final adapter = FixtureAdapter(
          (_) => ResponseBody(
            source.stream,
            200,
            headers: {
              'content-type': ['text/html'],
              'content-length': ['99999999'],
            },
          ),
        );
        final repo = ResourceSearchRepository(
          dio: Dio()..httpClientAdapter = adapter,
        );
        addTearDown(repo.close);
        await expectLater(
          repo
              .read(ResourceSite.u9, ResourceSite.u9.origin, CancelToken())
              .timeout(const Duration(seconds: 2)),
          throwsA(
            isA<CatalogFailure>().having(
              (e) => e.kind,
              'kind',
              CatalogFailureKind.malformed,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(source.hasListener, isFalse);
        await source.close();
      },
    );

    test(
      'oversized HTML stops its own stream without cancelling sibling reads',
      () async {
        var sent = 0;
        Stream<Uint8List> chunks() async* {
          for (var i = 0; i < 32; i++) {
            await Future<void>.delayed(Duration.zero);
            sent++;
            yield Uint8List(256 * 1024);
          }
        }

        final adapter = FixtureAdapter(
          (o) => o.uri.path == '/large'
              ? ResponseBody(
                  chunks(),
                  200,
                  headers: {
                    'content-type': ['text/html'],
                  },
                )
              : body('另一来源'),
        );
        final repo = ResourceSearchRepository(
          dio: Dio()..httpClientAdapter = adapter,
        );
        addTearDown(repo.close);
        final token = CancelToken();
        const site = ResourceSite.u9;
        await expectLater(
          repo.read(site, site.origin.resolve('/large'), token),
          throwsA(
            isA<CatalogFailure>().having(
              (e) => e.kind,
              'kind',
              CatalogFailureKind.malformed,
            ),
          ),
        );
        expect(token.isCancelled, isFalse);
        expect(await repo.read(site, site.origin, token), '另一来源');
        expect(sent, lessThanOrEqualTo(10));
      },
    );

    test(
      'preserves the decoded length limit across split UTF-8 sequences',
      () async {
        const limit = 2 * 1024 * 1024;
        final page = '${'中' * (limit - 2)}😀';
        final bytes = utf8.encode(page);
        final adapter = FixtureAdapter(
          (_) => ResponseBody(
            Stream.fromIterable([
              Uint8List.sublistView(bytes, 0, 1),
              Uint8List.sublistView(bytes, 1, bytes.length - 1),
              Uint8List.sublistView(bytes, bytes.length - 1),
            ]),
            200,
            headers: {
              'content-type': ['text/html'],
              'content-length': ['${bytes.length}'],
            },
          ),
        );
        final repo = ResourceSearchRepository(
          dio: Dio()..httpClientAdapter = adapter,
        );
        addTearDown(repo.close);
        expect(
          await repo.read(
            ResourceSite.u9,
            ResourceSite.u9.origin,
            CancelToken(),
          ),
          page,
        );
      },
    );

    test(
      'a page cancellation after headers remains a Dio cancellation',
      () async {
        final started = Completer<void>();
        final source = StreamController<Uint8List>(onListen: started.complete);
        final adapter = FixtureAdapter(
          (_) => ResponseBody(
            source.stream,
            200,
            headers: {
              'content-type': ['text/html'],
            },
          ),
        );
        final repo = ResourceSearchRepository(
          dio: Dio()..httpClientAdapter = adapter,
        );
        addTearDown(repo.close);
        final token = CancelToken();
        final result = expectLater(
          repo.read(ResourceSite.u9, ResourceSite.u9.origin, token),
          throwsA(
            isA<DioException>().having(CancelToken.isCancel, 'cancelled', true),
          ),
        );
        await started.future;
        token.cancel();
        await result;
        await source.close();
      },
    );

    test('site boundaries, referer and no account headers', () async {
      final adapter = FixtureAdapter((o) => body('<input name="key">'));
      final repo = ResourceSearchRepository(
        dio: Dio()..httpClientAdapter = adapter,
      );
      final token = CancelToken();
      final uri = await repo.searchUri(ResourceSite.kitty, 'DEMO-001', token);
      expect(uri.queryParameters['match'], 'and');
      expect(
        (await repo.searchUri(
          ResourceSite.kitty,
          'DEMO-001',
          token,
          broad: true,
        )).queryParameters['match'],
        '',
      );
      await repo.search(ResourceSite.kitty, uri, token);
      expect(
        adapter.calls.single.headers['Referer'],
        ResourceSite.kitty.origin.toString(),
      );
      expect(
        adapter.calls.single.headers.keys.map((s) => s.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(
        adapter.calls.single.headers.keys.map((s) => s.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(adapter.calls.single.followRedirects, isFalse);
      await expectLater(
        repo.read(
          ResourceSite.kitty,
          Uri.parse('https://other.example.test/'),
          token,
        ),
        throwsA(isA<CatalogFailure>()),
      );
      expect(adapter.calls.length, 1);
      repo.close();
    });
    for (final (status, kind) in [
      (403, CatalogFailureKind.denied),
      (429, CatalogFailureKind.rateLimited),
      (302, CatalogFailureKind.malformed),
    ]) {
      test('HTTP $status is not a successful empty search', () async {
        final adapter = FixtureAdapter((o) => body('', status: status));
        final repo = ResourceSearchRepository(
          dio: Dio()..httpClientAdapter = adapter,
        );
        await expectLater(
          repo.read(ResourceSite.u9, ResourceSite.u9.origin, CancelToken()),
          throwsA(isA<CatalogFailure>().having((e) => e.kind, 'kind', kind)),
        );
        expect(adapter.calls.length, 1);
        repo.close();
      });
    }
  });
  group('aggregation lifecycle', () {
    test('five lanes publish independently and deduplicate by hash, retaining source URIs', () async {
      final pending = Completer<ResourceSearchPage>();
      final repo = SearchStub()
        ..respond = (s, u) async => s == ResourceSite.u3
            ? pending.future
            : ResourceSearchPage([candidate(s)]);
      final c = ResourceSearchController(repo, film());
      final done = c.start();
      await Future<void>.delayed(Duration.zero);
      expect(c.results.length, 1);
      expect(c.results.single.sources.length, 4);
      expect(c.busy, isTrue);
      pending.complete(ResourceSearchPage([candidate(ResourceSite.u3)]));
      await done;
      expect(c.results.single.sources.length, 5);
      expect(c.results.single.resource.magnet, link);
      expect(repo.calls.length, 5);
      await c.start();
      expect(repo.calls.length, 5);
      c.dispose();
    });
    test(
      'unfiltered responses are rejected and repeated pages stop expansion',
      () async {
        final repo = SearchStub()
          ..respond = (s, u) async => ResourceSearchPage([
            candidate(s, title: 'OTHER-002', id: 'same'),
          ], next: s.origin.resolve('/?p=2'));
        final c = ResourceSearchController(repo, film());
        await c.start();
        expect(c.results, isEmpty);
        expect(repo.resolutions, isEmpty);
        expect(
          c.lanes
              .where(
                (l) => l.site == ResourceSite.u9 || l.site == ResourceSite.u3,
              )
              .every((l) => l.suspect),
          isTrue,
        );
        // Trusted sources can expose their actual next page, but do not auto-crawl it.
        expect(
          repo.calls.where((v) => v.$2.queryParameters['p'] == '2'),
          isEmpty,
        );
        await c.more();
        expect(c.results, isEmpty);
        c.dispose();
      },
    );
    test(
      'retry requests only failed source, successful pages are retained',
      () async {
        var fail = true;
        final repo = SearchStub()
          ..respond = (s, u) async {
            if (s == ResourceSite.kitty && fail) {
              throw const CatalogFailure('unavailable');
            }
            return ResourceSearchPage([candidate(s)]);
          };
        final c = ResourceSearchController(repo, film());
        await c.start();
        expect(c.hasFailures, isTrue);
        fail = false;
        await c.retry();
        expect(repo.calls.length, 6);
        expect(c.results.single.sources.length, 5);
        c.dispose();
      },
    );
    test('actual next page is requested only on more; unrelated variants are bounded', () async {
      final repo = SearchStub()
        ..respond = (s, u) async => ResourceSearchPage(
          [candidate(s)],
          next: u.queryParameters['p'] == null
              ? u.replace(queryParameters: {...u.queryParameters, 'p': '2'})
              : null,
        );
      final c = ResourceSearchController(repo, film());
      await c.start();
      expect(repo.calls.length, 5);
      await c.more();
      expect(repo.calls.length, 10);
      expect(
        repo.calls.skip(5).every((v) => v.$2.queryParameters['p'] == '2'),
        isTrue,
      );
      c.dispose();
    });
    test('detail budget retains unresolved candidates for explicit continuation', () async {
      final repo = SearchStub()
        ..respond = (s, u) async => s == ResourceSite.magnet
            ? ResourceSearchPage([
                for (var i = 0; i < 10; i++)
                  candidate(s, id: '$i', magnet: null),
              ])
            : const ResourceSearchPage([], explicitEmpty: true);
      repo.detail = (i) async =>
          'magnet:?xt=urn:btih:${int.parse(i.id).toRadixString(16).padLeft(40, '0')}';
      final c = ResourceSearchController(repo, film());
      await c.start();
      expect(c.results.length, 8);
      await c.more();
      expect(c.results.length, 10);
      expect(repo.resolutions.length, 10);
      c.dispose();
    });
    test(
      'one broken detail preserves later matches and retries only that detail',
      () async {
        var fail = true;
        final repo = SearchStub()
          ..respond = (s, u) async => s == ResourceSite.magnet
              ? ResourceSearchPage([
                  candidate(s, id: 'broken', magnet: null),
                  candidate(s, id: 'good', magnet: null),
                ])
              : const ResourceSearchPage([], explicitEmpty: true);
        repo.detail = (item) async {
          if (item.id == 'broken' && fail) {
            throw const CatalogFailure('detail failed');
          }
          return item.id == 'good' ? link : 'magnet:?xt=urn:btih:${'a' * 40}';
        };
        final c = ResourceSearchController(repo, film());
        await c.start();
        expect(c.results.length, 1);
        expect(c.hasFailures, isTrue);
        final pages = repo.calls.length;
        fail = false;
        await c.retry();
        expect(repo.calls.length, pages);
        expect(c.results.length, 2);
        expect(repo.resolutions, ['broken', 'good', 'broken']);
        c.dispose();
      },
    );
    test(
      'title fallback is automatic after bounded unrelated code queries',
      () async {
        final repo = SearchStub()
          ..respond = (s, u) async => ResourceSearchPage([
            candidate(
              s,
              title: u.queryParameters['q'] == film().title
                  ? 'DEMO-001'
                  : 'OTHER-002',
            ),
          ]);
        final c = ResourceSearchController(repo, film());
        await c.start();
        expect(c.results.length, 1);
        expect(
          repo.calls
              .skip(repo.calls.length - 5)
              .every((v) => v.$2.queryParameters['q'] == film().title),
          isTrue,
        );
        c.dispose();
      },
    );
    test('disposal cancels and ignores late results', () async {
      final pending = Completer<ResourceSearchPage>();
      final repo = SearchStub()..respond = (s, u) => pending.future;
      final c = ResourceSearchController(repo, film());
      var changes = 0;
      c.addListener(() => changes++);
      final done = c.start();
      await Future<void>.delayed(Duration.zero);
      c.dispose();
      final before = changes;
      pending.complete(ResourceSearchPage([candidate(ResourceSite.u3)]));
      await done;
      expect(changes, before);
      expect(c.results, isEmpty);
    });
  });
}
