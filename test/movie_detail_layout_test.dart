import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/features/library/movie_gallery.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'support.dart';
import 'support/detail_alignment.dart';
import 'javbus_test.dart' show fixture, page;

CatalogItem movieLayoutFixture({int count = 6}) => CatalogItem(
  id: 'javbus:movie:DEMO-001',
  kind: ContentKind.movie,
  title: 'DEMO-001 日落之后',
  subtitle: 'DEMO-001 · 2026-12-01',
  body: '',
  pageUrl: 'https://www.javbus.com/DEMO-001',
  coverUrl: 'https://images.example.test/cover.jpg',
  tags: const ['日常'],
  movieInfo: MovieInfo(
    fields: const {
      '识别码': 'DEMO-001',
      '发行日期': '2026-12-01',
      '时长': '120 分钟',
      '制作商': '虚构工作室名称很长也能完整换行',
      '系列': '街角系列',
    },
    vendors: const {
      '制作商': CatalogVendor(id: 'javbus:studio:demo', name: '虚构工作室名称很长也能完整换行'),
      '系列': CatalogVendor(id: 'javbus:series:demo', name: '街角系列'),
    },
    actresses: [
      for (var i = 1; i <= count; i++)
        CatalogItem(
          id: 'javbus:actress:actor$i',
          kind: ContentKind.actress,
          title: '示例演员$i',
          subtitle: '',
          body: '',
          pageUrl: 'https://www.javbus.com/star/actor$i',
          coverUrl: i == 2 ? null : 'https://images.example.test/actor$i.jpg',
        ),
    ],
    images: [
      for (var i = 1; i <= 4; i++)
        MovieImage(
          'https://images.example.test/thumb$i.jpg',
          'https://images.example.test/full$i.jpg',
        ),
    ],
  ),
);

class MovieLayoutRepository extends TestCatalogRepository {
  MovieLayoutRepository({this.count = 6});
  final int count;
  int resourceReads = 0;
  final filters = <String?>[];
  @override
  CatalogItem? find(String id) => id.startsWith('javbus:movie:')
      ? movieLayoutFixture(count: count)
      : CatalogItem(
          id: id,
          kind: ContentKind.actress,
          title: '演员资料示例',
          subtitle: '',
          body: '',
          pageUrl: 'https://www.javbus.com/star/${id.split(':').last}',
          actressInfo: const ActressInfo(
            fields: {'身高': '165cm'},
            firstWorks: ContentPage([], null),
          ),
        );
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    filters.add(query.filter);
    return const ContentPage([], null);
  }

  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) async {
    resourceReads++;
    return const [
      MovieResource(
        name: 'DEMO-001.1080p.mp4',
        magnet: 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
        size: '4.2 GB',
        date: '2026-12-01',
        tags: ['字幕'],
      ),
    ];
  }
}

Future<void> show(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: .2);
  await tester.pumpAndSettle();
}

Future<void> mountMovie(
  WidgetTester tester,
  MovieLayoutRepository repo,
  Size size,
  double scale,
  List<String> images,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(MemoryStore()),
        catalogProvider.overrideWithValue(repo),
        catalogMediaLoaderProvider.overrideWithValue((uri, referer, _) async {
          images.add(uri.path);
          if (uri.path == '/actor3.jpg') {
            throw Exception('fixture image unavailable');
          }
          return base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
          );
        }),
      ],
      child: const JNextApp(initialLocation: '/item/javbus:movie:DEMO-001'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('movie series links preserve identity, reject hostile paths and keep richer actor portraits', () {
    final source = fixture('detail').replaceFirst(
      '<p><span class="genre">',
      '<p><span class="header">系列:</span><a href="/series/collection">街角系列</a></p><p><span class="genre">',
    );
    final actor =
        '<ul><li><img src="/actor.jpg"><div class="star-name"><a href="/star/demo-a">林间</a></div></li></ul>';
    final parsed = JavbusParser.detail(
      page('$actor$source', path: '/DEMO-001'),
      'javbus:movie:DEMO-001',
    );
    expect(parsed.movieInfo!.vendors['系列']!.id, 'javbus:series:collection');
    expect(
      parsed.movieInfo!.actresses.first.coverUrl,
      'https://www.javbus.com/actor.jpg',
    );
    expect(
      JavbusParser.taxonomyUri('javbus:series:collection')!.path,
      '/series/collection',
    );
    for (final bad in [
      'https://outside.example/series/collection',
      '/uncensored/series/collection',
      '/studio/collection',
    ]) {
      final invalid = JavbusParser.detail(
        page(source.replaceAll('/series/collection', bad), path: '/DEMO-001'),
        'javbus:movie:DEMO-001',
      );
      expect(invalid.movieInfo!.vendors.containsKey('系列'), isFalse);
      expect(invalid.movieInfo!.fields['系列'], '街角系列');
    }
  });

  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets(
        'movie layout, cast folding, links, images and resource retention at $size scale=$scale',
        (tester) async {
          final repo = MovieLayoutRepository();
          final images = <String>[];
          await mountMovie(tester, repo, size, scale, images);
          expectDetailBaseline(tester, '发行日期', '2026-12-01');
          expectDetailBaseline(tester, '时长', '120 分钟');
          expectDetailBaseline(tester, '制作商', '虚构工作室名称很长也能完整换行');
          final dateRow = find.byKey(const ValueKey('movie-field-发行日期'));
          final durationRow = find.byKey(const ValueKey('movie-field-时长'));
          final seriesRow = find.byKey(const ValueKey('movie-field-系列'));
          for (final row in [dateRow, durationRow, seriesRow]) {
            expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
            if (scale == 1) expect(tester.getSize(row).height, 48);
          }
          if (size == const Size(1280, 800) && scale == 1) {
            expect(
              tester.getTopLeft(find.text('预览图')).dx,
              greaterThan(tester.getTopLeft(find.text('日落之后')).dx + 200),
            );
            expect(
              tester.getTopLeft(find.text('示例演员1')).dy,
              tester.getTopLeft(find.text('示例演员2')).dy,
            );
          }
          if (size == const Size(360, 800) && scale == 1) {
            expect(
              tester.getTopLeft(find.text('示例演员2')).dy,
              greaterThan(tester.getTopLeft(find.text('示例演员1')).dy),
            );
          }
          expect(find.text('示例演员5'), findsNothing);
          expect(images, isNot(contains('/actor5.jpg')));
          final toggle = find.byKey(const ValueKey('movie-cast-toggle'));
          await show(tester, toggle);
          expect(find.text('展开全部 6 位演员'), findsOneWidget);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(find.text('示例演员6'), findsOneWidget);
          expect(images, contains('/actor6.jpg'));
          await show(tester, find.text('示例演员1'));
          await tester.tap(find.text('示例演员1'));
          await tester.pumpAndSettle();
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.label == '演员资料',
            ),
            findsOneWidget,
          );
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(find.text('收起演员'), findsOneWidget);
          final series = find.byKey(const ValueKey('movie-field-系列'));
          await show(tester, series);
          await tester.tap(series);
          await tester.pumpAndSettle();
          expect(find.text('系列 · 街角系列'), findsOneWidget);
          expect(find.text('该系列暂时没有影片'), findsOneWidget);
          expect(repo.filters, contains('javbus:series:demo'));
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          await show(tester, toggle);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(find.text('示例演员5'), findsNothing);
          final preview = find.bySemanticsLabel('查看预览图 1');
          await tester.scrollUntilVisible(
            preview,
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await show(tester, preview);
          await tester.tap(preview);
          await tester.pumpAndSettle();
          expect(find.byType(MovieGallery), findsOneWidget);
          expect(find.text('1 / 4'), findsOneWidget);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          final copy = find.byTooltip('复制磁力');
          await tester.scrollUntilVisible(
            copy,
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await show(tester, copy);
          expect(repo.resourceReads, 1);
          expect(find.text('复制磁力'), findsNothing);
          if (scale == 1) {
            final row = find
                .ancestor(
                  of: find.text('DEMO-001.1080p.mp4'),
                  matching: find.byType(Container),
                )
                .first;
            expect(tester.getSize(row).height, lessThan(100));
          }
          expect(tester.getSize(copy).height, greaterThanOrEqualTo(48));
          final c = ProviderScope.containerOf(
            tester.element(find.byType(MovieDetail)),
          );
          await c.read(themeProvider.notifier).select(ThemeMode.dark);
          await tester.pumpAndSettle();
          tester.view.physicalSize = Size(size.height, size.width);
          await tester.pumpAndSettle();
          expect(repo.resourceReads, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets(
    'actor favorites remain independent through folding, rotation and re-expansion',
    (tester) async {
      await mountMovie(
        tester,
        MovieLayoutRepository(),
        const Size(360, 800),
        1,
        [],
      );
      final toggle = find.byKey(const ValueKey('movie-cast-toggle'));
      await show(tester, toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      Finder actorFavorite() => find.descendant(
        of: find.byKey(const ValueKey('javbus:actress:actor6')),
        matching: find.byType(FavoriteButton),
      );
      await show(tester, actorFavorite());
      await tester.tap(actorFavorite());
      await tester.pumpAndSettle();
      final c = ProviderScope.containerOf(
        tester.element(find.byType(MovieDetail)),
      );
      expect(c.read(favoritesProvider).requireValue, {'javbus:actress:actor6'});
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(find.text('示例演员6'), findsOneWidget);
      expect(
        find.descendant(of: actorFavorite(), matching: find.byTooltip('取消收藏')),
        findsOneWidget,
      );
      await show(tester, toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: actorFavorite(), matching: find.byTooltip('取消收藏')),
        findsOneWidget,
      );
      expect(c.read(favoritesProvider).requireValue, {'javbus:actress:actor6'});
    },
  );
  testWidgets('four actors need no fold control', (tester) async {
    await mountMovie(
      tester,
      MovieLayoutRepository(count: 4),
      const Size(360, 800),
      1,
      [],
    );
    expect(find.byKey(const ValueKey('movie-cast-toggle')), findsNothing);
    expect(find.text('示例演员4'), findsOneWidget);
  });
}
