import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jnext/features/library/genre_picker.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/feed_controller.dart';

import 'javbus_test.dart' show fixture, page, body, client, FixtureAdapter;
import 'support.dart';

class ControlledGenres extends TestCatalogRepository {
  final calls = <Completer<List<CatalogGenre>>>[];
  @override
  Future<List<CatalogGenre>> fetchGenres() {
    final call = Completer<List<CatalogGenre>>();
    calls.add(call);
    return call.future;
  }
}

void main() {
  test('genre directory keeps stable IDs and groups, excludes navigation and other sections', () {
    final genres = JavbusParser.genres(page(fixture('genres'), path: '/genre'));
    expect(genres.map((e) => e.id), [
      'javbus:genre:daily',
      'javbus:genre:story',
      'javbus:genre:hd',
    ]);
    expect(genres.map((e) => e.name), ['日常', '剧情与旅行', '高清']);
    expect(genres.map((e) => e.group), ['主题', '主题', '画面']);
    expect(
      () => JavbusParser.genres(page('<h4>访问受限</h4>', path: '/genre')),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('actress directory deduplicates, handles absent portraits and follows actual directory pagination', () {
    final first = JavbusParser.actresses(
      page(fixture('actresses'), path: '/actresses'),
      0,
    );
    expect(first.items.map((e) => e.id), [
      'javbus:actress:alpha',
      'javbus:actress:beta',
    ]);
    expect(first.items.last.coverUrl, isNull);
    expect(first.nextUrl!.path, '/actresses/7');
    final last = JavbusParser.actresses(
      page(
        fixture('actresses')
            .replaceAll('<a id="next" href="/actresses/7">下一页</a>', ''),
        path: '/actresses/7',
      ),
      1,
    );
    expect(last.nextPage, isNull);
    expect(
      () => JavbusParser.actresses(
        page(
          fixture('actresses').replaceAll('/actresses/7', '/star/alpha/7'),
          path: '/actresses',
        ),
        0,
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test(
    'profile parses supplied fields only and carries its first work page',
    () {
      final item = JavbusParser.actressDetail(
        page(fixture('actress'), path: '/star/alpha'),
        'javbus:actress:alpha',
      );
      expect(item.title, '林间');
      expect(item.kind, ContentKind.actress);
      expect(item.actressInfo!.fields, {
        '生日': '2000-01-02',
        '年龄': '26',
        '身高': '165cm',
        '罩杯': 'C',
        '爱好': '绘画：水彩',
      });
      expect(item.actressInfo!.firstWorks!.items, hasLength(2));
      expect(item.actressInfo!.firstWorks!.nextUrl!.path, '/star/alpha/7');
      expect(item.actressInfo!.worksError, isNull);
    },
  );
  test('valid profile survives unreadable works and empty works differ from denied access', () {
    final profile = fixture('actress').split('<div id="waterfall">').first;
    final broken = JavbusParser.actressDetail(
      page(profile, path: '/star/alpha'),
      'javbus:actress:alpha',
    );
    expect(broken.title, '林间');
    expect(broken.actressInfo!.worksError, isA<CatalogFailure>());
    final empty = JavbusParser.actressDetail(
      page('$profile<div id="waterfall"></div>', path: '/star/alpha'),
      'javbus:actress:alpha',
    );
    expect(empty.actressInfo!.firstWorks!.items, isEmpty);
    final denied = JavbusParser.actressDetail(
      page(
        '$profile<div id="waterfall"></div><p>权限不足</p>',
        path: '/star/alpha',
      ),
      'javbus:actress:alpha',
    );
    expect(denied.actressInfo!.firstWorks, isNull);
    expect(denied.actressInfo!.worksError, isA<CatalogFailure>());
  });
  test('filtered movie pages reject another scope and preserve genuine next addresses', () {
    final response = fixture('list').replaceAll('/page/7', '/genre/daily/7');
    final result = JavbusParser.listing(
      page(response, path: '/genre/daily'),
      0,
      search: false,
      filter: 'javbus:genre:daily',
    );
    expect(result.nextUrl!.path, '/genre/daily/7');
    for (final wrong in ['/genre/story/7', '/star/alpha/7', '/page/7']) {
      expect(
        () => JavbusParser.listing(
          page(
            response.replaceAll('/genre/daily/7', wrong),
            path: '/genre/daily',
          ),
          0,
          search: false,
          filter: 'javbus:genre:daily',
        ),
        throwsA(isA<CatalogFailure>()),
      );
    }
    final empty = JavbusParser.listing(
      page('<h4>沒有您要的結果！</h4>', path: '/genre/daily', status: 404),
      0,
      search: false,
      filter: 'javbus:genre:daily',
      allowEmpty: true,
    );
    expect(empty.items, isEmpty);
    expect(
      () => JavbusParser.listing(
        page('<title>404 Not Found</title>', path: '/genre/daily', status: 404),
        0,
        search: false,
        filter: 'javbus:genre:daily',
        allowEmpty: true,
      ),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('seeded works use one profile request, then fetch actual next URL; refresh returns to page one', () async {
    final adapter = FixtureAdapter((_) => body(fixture('actress')));
    final repo = JavbusCatalogRepository(
      MemoryStore(),
      client: client(adapter),
    );
    final actress = await repo.load('javbus:actress:alpha');
    final feed = FeedController(
      repo,
      const FeedQuery(ContentKind.movie, filter: 'javbus:actress:alpha'),
      initialPage: actress!.actressInfo!.firstWorks,
    );
    expect(adapter.calls, hasLength(1));
    expect(feed.items, hasLength(2));
    await feed.loadMore();
    expect(adapter.calls.last.uri.path, '/star/alpha/7');
    // The fixture repeats its next URL on page seven, so failure must retain page one.
    expect(feed.error, isA<CatalogFailure>());
    expect(feed.items, hasLength(2));
    await feed.refresh();
    expect(adapter.calls.last.uri.path, '/star/alpha');
    expect(feed.error, isNull);
    feed.dispose();
    repo.client.close();
  });
  test('real genres and actresses never use mock fallback and saved actress summaries restore offline', () async {
    final store = MemoryStore();
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.path == '/genre'
            ? fixture('genres')
            : r.uri.path == '/actresses'
            ? fixture('actresses')
            : r.uri.path.startsWith('/star/')
            ? fixture('actress')
            : fixture('list').replaceAll('/page/7', '/genre/daily/7'),
      ),
    );
    final repo = JavbusCatalogRepository(store, client: client(adapter));
    expect((await repo.fetchGenres()).first.id, 'javbus:genre:daily');
    final actors = await repo.fetch(const FeedQuery(ContentKind.actress), 0);
    expect(actors.items.first.id, 'javbus:actress:alpha');
    final actor = await repo.load(actors.items.first.id);
    await store.setFavorite(
      actor!.id,
      true,
      owner: 'javbus:guest',
      summary: actor,
    );
    final offline = FixtureAdapter((_) => body('unavailable', status: 503));
    final reopened = JavbusCatalogRepository(store, client: client(offline));
    final saved = await reopened.summary(actor.id);
    expect(saved!.title, '林间');
    expect(saved.kind, ContentKind.actress);
    expect(offline.calls, isEmpty);
    await expectLater(
      reopened.fetch(
        const FeedQuery(ContentKind.movie, filter: 'javbus:genre:daily'),
        0,
      ),
      throwsA(isA<CatalogFailure>()),
    );
    await expectLater(
      reopened.fetch(const FeedQuery(ContentKind.actress), 0),
      throwsA(isA<CatalogFailure>()),
    );
    await expectLater(
      repo.fetch(
        const FeedQuery(ContentKind.movie, filter: 'javbus:genre:daily'),
        1,
        pageUrl: Uri.parse('https://www.javbus.com/genre/story/7'),
      ),
      throwsA(isA<CatalogFailure>()),
    );
    repo.client.close();
    reopened.client.close();
  });
  test('live genre provider ignores late results and retains data on refresh failure', () async {
    final repo = ControlledGenres();
    final container = ProviderContainer(
      overrides: [catalogProvider.overrideWithValue(repo)],
    );
    final provider = genreDirectoryProvider('bus');
    container.listen(provider, (_, _) {});
    final old = repo.calls.single;
    final latest = container.refresh(provider.future);
    repo.calls.last.complete([const CatalogGenre(id: 'new', name: '新目录')]);
    await latest;
    old.complete([const CatalogGenre(id: 'old', name: '旧目录')]);
    await container.pump();
    expect(container.read(provider).requireValue.single.id, 'new');

    final failed = container.refresh(provider.future);
    repo.calls.last.completeError(const CatalogFailure('断网'));
    await expectLater(failed, throwsA(isA<CatalogFailure>()));
    expect(container.read(provider).value!.single.id, 'new');
    expect(container.read(provider).hasError, isTrue);

    container.invalidate(provider);
    await container.pump();
    final disposed = repo.calls.last;
    expect(disposed.isCompleted, isFalse);
    container.dispose();
    disposed.complete([]);
    await Future<void>.delayed(Duration.zero);
  });
}
