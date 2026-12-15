import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';

import 'javbus_test.dart' show fixture, page, body, client, FixtureAdapter;
import 'movie_detail_layout_test.dart' show MovieLayoutRepository, mountMovie;
import 'support.dart';

String relatedMarkup() =>
    '''
<h4>推薦 投放廣告</h4><div id="related-waterfall">
<a class="movie-box" href="/AD-001" title="广告"></a></div>
<h4>同類影片</h4><div id="related-waterfall">
${[for (var i = 1; i <= 7; i++) '<a class="movie-box" href="/DEMO-${100 + i}" title="虚构推荐$i"><img data-src="/pics/thumb/related$i.jpg"></a>'].join()}
<a class="movie-box" href="/demo-101" title="重复"></a>
<a class="movie-box" href="/DEMO-001" title="当前影片"></a>
<a class="movie-box" href="https://outside.example/DEMO-999" title="外链"></a>
<a class="movie-box" href="https://www.javbus.com:bad/DEMO-999" title="畸形链接"></a>
<a class="movie-box" href="/DEMO-999?redirect=yes" title="非详情地址"></a>
<a class="movie-box" href="/DEMO-999#fragment" title="片段"></a>
<a class="movie-box" href="/DEMO-998"><span></span></a>
</div><h4>論壇熱帖</h4><div id="related-waterfall">
<a class="movie-box" href="/forum/forum.php?mod=viewthread&tid=100" title="帖子"></a>
<a class="movie-box" href="/POST-999" title="也不能混入此区块"></a></div>
''';

CatalogItem parsedRelated() => JavbusParser.detail(
  page('${fixture('detail')}${relatedMarkup()}', path: '/DEMO-001'),
  'javbus:movie:DEMO-001',
);

class RelatedRepository extends MovieLayoutRepository {
  RelatedRepository({this.hasRelated = true});
  final bool hasRelated;
  final loads = <String>[];
  @override
  CatalogItem? find(String id) => CatalogItem(
    id: id,
    kind: ContentKind.movie,
    title: id == 'javbus:movie:DEMO-001' ? '虚构原影片' : '虚构目标影片',
    subtitle: '',
    body: '',
    movieCode: id.split(':').last,
    pageUrl: 'https://www.javbus.com/${id.split(':').last}',
    movieInfo: MovieInfo(
      fields: {'识别码': id.split(':').last},
      relatedMovies: hasRelated && id == 'javbus:movie:DEMO-001'
          ? parsedRelated().movieInfo!.relatedMovies
          : const [],
    ),
  );
  @override
  Future<CatalogItem?> load(String id) async {
    loads.add(id);
    return find(id);
  }

  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) async {
    resourceReads++;
    return [
      for (var i = 1; i <= 6; i++)
        MovieResource(
          name: '虚构资源$i',
          magnet: 'magnet:?xt=urn:btih:${i.toRadixString(16).padLeft(40, '0')}',
        ),
    ];
  }
}

void main() {
  test(
    'only movie recommendations preserve order, safe links and variable count',
    () {
      final related = parsedRelated().movieInfo!.relatedMovies!;
      expect(related.length, 7);
      expect(related.map((m) => m.id), [
        for (var i = 1; i <= 7; i++) 'javbus:movie:DEMO-${100 + i}',
      ]);
      expect(related.first.title, '虚构推荐1');
      expect(
        related.first.coverUrl,
        'https://www.javbus.com/pics/thumb/related1.jpg',
      );
      expect(related.first.pageUrl, 'https://www.javbus.com/DEMO-101');
      expect(related.first.movieCode, 'DEMO-101');
      expect(related.first.releaseDate, isNull);
      expect(related.first.resourceTags, isEmpty);
      final empty = JavbusParser.detail(
        page(fixture('detail'), path: '/DEMO-001'),
        'javbus:movie:DEMO-001',
      );
      expect(empty.movieInfo!.relatedMovies, isEmpty);
      final decoded = CacheSnapshots.decodeItem(
        jsonDecode(jsonEncode(CacheSnapshots.item(parsedRelated()))),
      );
      expect(decoded.movieInfo!.relatedMovies!.last.id, related.last.id);
    },
  );

  late Directory root;
  late DiskCache cache;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('jnext-related-');
    cache = DiskCache(() async => root);
  });
  tearDown(() async => root.delete(recursive: true));

  Future<void> legacySnapshot() async {
    final json = CacheSnapshots.item(parsedRelated());
    (json['movie'] as Map).remove('related');
    await cache.writeJson('v1/detail/javbus:movie:DEMO-001', json);
  }

  test('legacy snapshot is enriched once and reopened detail needs no recommendation GET', () async {
    await legacySnapshot();
    var reads = 0;
    final transport = client(
      FixtureAdapter((r) {
        reads++;
        return body('${fixture('detail')}${relatedMarkup()}');
      }),
    );
    addTearDown(transport.close);
    final repository = JavbusCatalogRepository(
      MemoryStore(),
      client: transport,
      cache: cache,
    );
    expect(
      (await repository.load('javbus:movie:DEMO-001'))!
          .movieInfo!
          .relatedMovies!
          .length,
      7,
    );
    final reopened = JavbusCatalogRepository(
      MemoryStore(),
      client: transport,
      cache: DiskCache(() async => root),
    );
    expect(
      (await reopened.load('javbus:movie:DEMO-001'))!
          .movieInfo!
          .relatedMovies!
          .length,
      7,
    );
    expect(reads, 1);
  });

  test('offline enrichment retains legacy detail without marking recommendations checked', () async {
    await legacySnapshot();
    final transport = client(
      FixtureAdapter(
        (r) => throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        ),
      ),
    );
    addTearDown(transport.close);
    final repository = JavbusCatalogRepository(
      MemoryStore(),
      client: transport,
      cache: cache,
    );
    final saved = await repository.load('javbus:movie:DEMO-001');
    expect(saved!.title, parsedRelated().title);
    expect(saved.movieInfo!.relatedMovies, isNull);
  });

  for (final status in [403, 404]) {
    test(
      'confirmed $status cannot fall back to old detail during enrichment',
      () async {
        await legacySnapshot();
        final transport = client(
          FixtureAdapter((_) => body('Unavailable', status: status)),
        );
        addTearDown(transport.close);
        final repository = JavbusCatalogRepository(
          MemoryStore(),
          client: transport,
          cache: cache,
        );
        await expectLater(
          repository.load('javbus:movie:DEMO-001'),
          throwsA(isA<CatalogFailure>()),
        );
      },
    );
  }

  for (final type in [
    DioExceptionType.cancel,
    DioExceptionType.badCertificate,
  ]) {
    test(
      'non-network $type cannot silently enrich from a legacy snapshot',
      () async {
        await legacySnapshot();
        final transport = client(
          FixtureAdapter(
            (r) => throw DioException(requestOptions: r, type: type),
          ),
        );
        addTearDown(transport.close);
        final repository = JavbusCatalogRepository(
          MemoryStore(),
          client: transport,
          cache: cache,
        );
        await expectLater(
          repository.load('javbus:movie:DEMO-001'),
          throwsA(
            predicate(
              (e) => e is CatalogFailure && e is! CatalogNetworkFailure,
            ),
          ),
        );
      },
    );
  }

  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'related cards follow resources, lazy navigation and return at $size dark=$dark',
        (tester) async {
          tester.platformDispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final repository = RelatedRepository();
          await mountMovie(tester, repository, size, 1.3, []);
          final scrollable = find
              .descendant(
                of: find.byType(MovieDetail),
                matching: find.byType(Scrollable),
              )
              .last;
          await tester.scrollUntilVisible(
            find.text('虚构资源6'),
            250,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          final resourceOffset = tester
              .state<ScrollableState>(scrollable)
              .position
              .pixels;
          await tester.scrollUntilVisible(
            find.text('相关影片'),
            250,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          expect(
            tester.state<ScrollableState>(scrollable).position.pixels,
            greaterThanOrEqualTo(resourceOffset),
          );
          expect(repository.resourceReads, 1);
          expect(repository.loads, ['javbus:movie:DEMO-001']);
          await tester.ensureVisible(find.text('虚构推荐1'));
          await tester.pumpAndSettle();
          final grid =
              tester
                      .widget<SliverGrid>(
                        find.descendant(
                          of: find.byType(ItemGrid),
                          matching: find.byType(SliverGrid),
                        ),
                      )
                      .gridDelegate
                  as SliverGridDelegateWithFixedCrossAxisCount;
          final nextRow = find.byWidgetPredicate(
            (w) =>
                w is MovieCard &&
                w.id == 'javbus:movie:DEMO-${101 + grid.crossAxisCount}',
          );
          final nextPoster = find
              .descendant(of: nextRow, matching: find.byType(AspectRatio))
              .first;
          expect(
            tester.getTopLeft(nextPoster).dy -
                tester.getBottomLeft(find.text('DEMO-101')).dy,
            inInclusiveRange(0, 24 * 1.3),
          );
          expect(
            find.ancestor(
              of: find.byType(ItemCard).first,
              matching: find.byType(MovieCardGestures),
            ),
            findsOneWidget,
          );
          final before = tester
              .state<ScrollableState>(scrollable)
              .position
              .pixels;
          await tester.tap(find.text('虚构推荐1'));
          await tester.pumpAndSettle();
          expect(find.text('虚构目标影片'), findsOneWidget);
          expect(repository.loads, [
            'javbus:movie:DEMO-001',
            'javbus:movie:DEMO-101',
          ]);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(
            tester.state<ScrollableState>(scrollable).position.pixels,
            closeTo(before, 1),
          );
          expect(find.text('虚构推荐1'), findsOneWidget);
          await tester.pump(const Duration(seconds: 3));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('no related data hides the entire section', (tester) async {
    await mountMovie(
      tester,
      RelatedRepository(hasRelated: false),
      const Size(390, 844),
      1,
      [],
    );
    expect(find.text('相关影片'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  for (final window in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets(
      'holding an upward drag at the bottom keeps posters stable at $window',
      (tester) async {
        final repo = RelatedRepository();
        await mountMovie(tester, repo, window, 1, []);
        final scrollable = find
            .descendant(
              of: find.byType(MovieDetail),
              matching: find.byType(Scrollable),
            )
            .last;
        await tester.scrollUntilVisible(
          find.text('相关影片'),
          250,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        final position = tester.state<ScrollableState>(scrollable).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        final card = find.byWidgetPredicate(
          (w) => w is MovieCard && w.id == 'javbus:movie:DEMO-107',
        );
        final poster = find
            .descendant(of: card, matching: find.byType(AspectRatio))
            .first;
        final before = tester.getRect(poster);
        final finger = await tester.startGesture(tester.getCenter(card));
        for (var i = 0; i < 5; i++) {
          await finger.moveBy(const Offset(0, -30));
          await tester.pump(const Duration(milliseconds: 32));
          final during = tester.getRect(poster);
          expect(during.height, closeTo(before.height, .1));
          expect(during.bottom, closeTo(before.bottom, .1));
        }
        await finger.up();
        await tester.pumpAndSettle();
        await tester.drag(scrollable, const Offset(0, 200));
        await tester.pumpAndSettle();
        expect(position.pixels, lessThan(position.maxScrollExtent));
        expect(repo.resourceReads, 1);
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }

  for (final (window, expectedColumns) in [
    (const Size(640, 960), [4, 3, 2]),
    (const Size(800, 1280), [5, 4, 3]),
    (const Size(1280, 800), [4, 3, 2]),
    (const Size(844, 390), [2, 2, 2]),
  ]) {
    testWidgets(
      'related cards use full content width and global sizes at $window',
      (tester) async {
        await mountMovie(tester, RelatedRepository(), window, 1, []);
        final scrollable = find
            .descendant(
              of: find.byType(MovieDetail),
              matching: find.byType(Scrollable),
            )
            .last;
        await tester.scrollUntilVisible(
          find.text('相关影片'),
          250,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        final headingLeft = tester.getTopLeft(find.text('相关影片')).dx;
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ItemGrid)),
        );
        final columns = <int>[];
        for (final size in MovieCardSize.values) {
          await container.read(movieCardSizeProvider.notifier).select(size);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('虚构推荐1'));
          await tester.pumpAndSettle();
          final grid = tester.widget<SliverGrid>(
            find.descendant(
              of: find.byType(ItemGrid),
              matching: find.byType(SliverGrid),
            ),
          );
          final count =
              (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
                  .crossAxisCount;
          columns.add(count);
          final viewport = tester.getRect(scrollable);
          final card = tester.getRect(find.byType(MovieCard).first);
          expect(
            card.width,
            closeTo(
              window.shortestSide >= 600
                  ? switch (size) {
                      MovieCardSize.small => 140.0,
                      MovieCardSize.medium => 180.0,
                      MovieCardSize.large => 240.0,
                    }
                  : (viewport.width - 32 - 12 * (count - 1)) / count,
              .1,
            ),
          );
          expect(card.left, closeTo(viewport.left + 16, .1));
          expect(headingLeft, closeTo(card.left, .1));
          expect(tester.takeException(), isNull);
        }
        expect(columns, expectedColumns);
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }
}
