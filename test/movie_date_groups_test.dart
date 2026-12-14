import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/library/movie_date.dart';
import 'package:jnext/features/library/movie_date_groups.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/feed_controller.dart';

import 'javbus_test.dart' show fixture, page, body, client, FixtureAdapter;
import 'support.dart';

CatalogItem movie(String id, String? date) => CatalogItem(
  id: 'javbus:movie:$id',
  kind: ContentKind.movie,
  title: '影片 $id',
  subtitle: '$id  ·  ${date ?? ''}',
  body: '',
  releaseDate: date,
  movieCode: id,
  pageUrl: 'https://www.javbus.com/$id',
);

class PagedMovies extends TestCatalogRepository {
  bool fail = true;
  int calls = 0;
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    calls++;
    if (page > 0 && fail) throw const CatalogFailure('分页失败');
    return page == 0
        ? ContentPage(
            [movie('A', '2026-12-05'), movie('B', '2026-12-03')],
            1,
            nextUrl: Uri.parse('https://www.javbus.com/page/2'),
          )
        : ContentPage([
            movie('B', '2026-12-03'),
            movie('C', '2026-12-03'),
            movie('D', '2026-11-24'),
            movie('E', '2026-12-05'),
            movie('F', null),
          ], null);
  }
}

Future<void> mount(
  WidgetTester tester,
  List<CatalogItem> items, {
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => ProviderScope(child: child!),
      theme: AppTheme.material(AppTheme.light),
      home: FTheme(
        data: AppTheme.light,
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(360, 800),
            textScaler: TextScaler.linear(scale),
          ),
          child: Scaffold(
            body: CustomScrollView(slivers: [MovieDateGroups(items: items)]),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('release date uses calendar days and comment month/year thresholds', () {
    final now = DateTime(2026, 12, 8, 0, 1);
    for (final (value, label) in [
      ('2026-12-08', '今天'),
      ('2026-12-07', '1 天前'),
      ('2026-12-02', '6 天前'),
      ('2026-12-01', '12月1日'),
      ('2025-12-30', '2025年12月30日'),
      ('2026-12-18', '2026年12月18日'),
    ]) {
      expect(MovieDate.label(MovieDate.parse(value)!, now), label);
    }
    expect(
      MovieDate.label(MovieDate.parse('2026-12-30')!, DateTime(2027, 1, 1)),
      '2 天前',
    );
    expect(MovieDate.parse('2026-02-30'), isNull);
    expect(MovieDate.parse('2026-12-08 09:00'), isNull);
    expect(MovieDate.parse(null), isNull);
  });

  test('structured listing date survives duplicate cards, detail and cached summaries', () async {
    final store = MemoryStore();
    final transport = client(
      FixtureAdapter(
        (r) => body(fixture(r.uri.path == '/DEMO-001' ? 'detail' : 'list')),
      ),
    );
    addTearDown(transport.close);
    final repo = JavbusCatalogRepository(store, client: transport);
    final items = (await repo.fetch(
      const FeedQuery(ContentKind.movie),
      0,
    )).items;
    expect(items.first.releaseDate, '2026-01-01');
    expect(items.first.movieCode, 'DEMO-001');
    expect(items.last.releaseDate, isNull);
    await store.visit(items.first.id, 'movie', summary: items.first);
    final restored = await JavbusCatalogRepository(
      store,
      client: transport,
    ).summaries([items.first.id]);
    expect(restored.single.releaseDate, items.first.releaseDate);
    expect(restored.single.movieCode, items.first.movieCode);
    final raw =
        jsonDecode(store.values['catalog-summary/${items.first.id}']!) as Map;
    raw.remove('releaseDate');
    raw.remove('movieCode');
    store.values['catalog-summary/${items.first.id}'] = jsonEncode(raw);
    final old = await JavbusCatalogRepository(
      store,
      client: transport,
    ).summaries([items.first.id]);
    expect(old.single.releaseDate, isNull);
    final detail = await repo.load(items.first.id);
    expect(repo.find(items.first.id)!.releaseDate, detail!.releaseDate);
    final invalid = JavbusParser.listing(
      page(fixture('list').replaceAll('2026-01-01', '2026-02-30')),
      0,
      search: false,
    );
    expect(invalid.items.first.releaseDate, isNull);
  });

  test('pagination preserves order on failure, merges adjacent days and marks date returns', () async {
    final repo = PagedMovies();
    final feed = FeedController(repo, const FeedQuery(ContentKind.movie));
    addTearDown(feed.dispose);
    await feed.refresh();
    await feed.loadMore();
    expect(feed.items.map((e) => e.movieCode), ['A', 'B']);
    expect(feed.error, isNotNull);
    repo.fail = false;
    await feed.retry();
    expect(feed.items.map((e) => e.movieCode), ['A', 'B', 'C', 'D', 'E', 'F']);
    final groups = groupMovieDates(feed.items);
    expect(groups.map((g) => g.items.length), [1, 2, 1, 1, 1]);
    expect(groups.map((g) => g.continued), [false, false, false, true, false]);
    expect(groups.last.date, isNull);
    expect(repo.calls, 3);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets(
      'pinned date and full-date toggle retain lazy cards at font $scale',
      (tester) async {
        final date = '2026-12-05';
        await mount(tester, [
          for (var i = 0; i < 50; i++) movie('D$i', date),
          movie('OLD', '2025-01-01'),
        ], scale: scale);
        final label = MovieDate.label(MovieDate.parse(date)!, DateTime.now());
        expect(find.text(label), findsOneWidget);
        expect(find.text('影片 D49'), findsNothing);
        expect(find.text('D0  ·  $date'), findsNothing);
        final tooltip = find.byTooltip('2026年12月5日').first;
        await tester.tap(tooltip);
        await tester.pumpAndSettle();
        expect(find.text('2026年12月5日'), findsOneWidget);
        final headerTop = tester.getTopLeft(tooltip).dy;
        final scroll = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        scroll.jumpTo(1000);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(tooltip).dy, headerTop);
        await tester.tap(tooltip);
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        expect(scroll.pixels, 1000);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unknown dates keep a correctly sized pinned header', (
    tester,
  ) async {
    await mount(tester, [for (var i = 0; i < 20; i++) movie('U$i', null)]);
    expect(find.text('日期未提供'), findsOneWidget);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(700);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('日期未提供')).dy, greaterThanOrEqualTo(0));
    expect(tester.takeException(), isNull);
  });
}
