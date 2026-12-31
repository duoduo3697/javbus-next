import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:jnext/app/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';

class _MeasuredCard extends MovieCardContent {
  _MeasuredCard(String name, {super.tags, super.history, super.code})
    : super(title: name, hasAction: true);

  int measurements = 0;

  @override
  double textWidth(double cell) {
    measurements++;
    return super.textWidth(cell);
  }
}

void main() {
  Future<ProviderContainer> mount(
    WidgetTester tester,
    Size size, {
    double textScale = 1,
    bool dark = false,
    bool numberAsTitle = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.material(dark ? AppTheme.dark : AppTheme.light),
          builder: (context, child) => FTheme(
            data: dark ? AppTheme.dark : AppTheme.light,
            child: child!,
          ),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(textScale),
            ),
            child: Scaffold(
              body: MovieCardGestures(
                child: CustomScrollView(
                  slivers: [
                    ItemGrid(
                      items: [
                        for (var i = 0; i < 60; i++)
                          CatalogItem(
                            id: 'movie-$i',
                            kind: ContentKind.movie,
                            title: numberAsTitle
                                ? 'TEST-$i'
                                : '长片名在超过一行后渐隐并保持完整无障碍名称 $i',
                            subtitle: '',
                            body: '',
                            movieCode: 'TEST-$i',
                            releaseDate: '2026-12-10',
                            resourceTags: const ['高清', '字幕'],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  int columns(WidgetTester tester) =>
      (tester.widget<SliverGrid>(find.byType(SliverGrid)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount;

  testWidgets('scroll keeps the delegate and refresh binds the new item', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    CatalogItem? opened;
    Future<void> render(
      String subtitle, {
      bool tags = false,
      double scale = 1,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) =>
                FTheme(data: AppTheme.light, child: child!),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(412, 892),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: CustomScrollView(
                  controller: scroll,
                  slivers: [
                    ItemGrid(
                      items: [
                        for (var i = 0; i < 51; i++)
                          CatalogItem(
                            id: 'movie-$i',
                            kind: ContentKind.movie,
                            title: '影片 $i',
                            subtitle: subtitle,
                            body: '',
                            resourceTags: tags ? ['高清', '字幕'] : [],
                          ),
                      ],
                      onOpen: (item) => opened = item,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    SliverGrid grid() => tester.widget(find.byType(SliverGrid));
    await render('old');
    final initial = grid();
    for (var i = 1; i <= 10; i++) {
      scroll.jumpTo(i * 3);
      await tester.pump();
    }
    expect(grid(), same(initial));
    await render('new');
    expect(grid().gridDelegate.shouldRelayout(initial.gridDelegate), isFalse);
    await tester.tap(find.byType(ItemCard).first);
    expect(opened?.subtitle, 'new');
    await render('new', tags: true);
    expect(grid().gridDelegate.shouldRelayout(initial.gridDelegate), isTrue);
    expect(find.text('高清'), findsWidgets);
    final tagged = grid();
    await render('new', tags: true, scale: 1.4);
    expect(grid().gridDelegate.shouldRelayout(tagged.gridDelegate), isTrue);
  });

  testWidgets('history reuses heights by ID and regroups changed rows', (
    tester,
  ) async {
    await mount(tester, const Size(390, 844));
    final context = tester.element(find.byType(ItemGrid));
    var ids = ['a', 'b', 'c', 'd', 'e'];
    final cards = {
      for (final id in ids)
        id: _MeasuredCard(id, tags: id == 'c' ? ['高清', '字幕'] : []),
    };
    MovieGridMetrics? previous;
    void check(double width, List<String> expected) {
      final contents = [for (final id in ids) cards[id]!];
      for (final card in contents) {
        card.measurements = 0;
      }
      final next = MovieGridMetrics(
        context,
        width,
        MovieCardSize.medium,
        contents: contents,
        ids: ids,
        previous: previous,
      );
      expect([
        for (final id in ids)
          if (cards[id]!.measurements > 0) id,
      ], expected);
      final full = MovieGridMetrics(
        context,
        width,
        MovieCardSize.medium,
        contents: contents,
      );
      expect(next.rowHeights, full.rowHeights);
      expect(next.rowOffsets, full.rowOffsets);
      previous = next;
    }

    check(390, ids);
    ids = ['c', 'b', 'e', 'd'];
    check(390, []);
    cards['e'] = _MeasuredCard(
      'e',
      code: 'TEST-0123456789',
      history: '浏览于 02-01 12:00',
    );
    check(390, ['e']);
    cards['c'] = _MeasuredCard('c');
    check(390, ['c']);
    check(360, ids);
  });

  testWidgets(
    'appending cards remeasures the incomplete row and changed suffix only',
    (tester) async {
      await mount(tester, const Size(390, 844));
      final context = tester.element(find.byType(ItemGrid));
      final cards = [
        for (var i = 0; i < 7; i++)
          MovieCardContent(title: '影片 $i', code: 'TEST-$i'),
        const MovieCardContent(title: '长标题', tags: ['高清', '字幕', '其他资源标记']),
      ];
      MovieGridMetrics full(int n) => MovieGridMetrics(
        context,
        390,
        MovieCardSize.medium,
        contents: cards.take(n).toList(),
      );
      var previous = full(5);
      expect(previous.columns, 2);
      void check(int unchanged, List<int> expected) {
        final measured = <int>[];
        final next = MovieGridMetrics.indexed(
          context,
          390,
          MovieCardSize.medium,
          count: cards.length,
          previous: previous,
          unchanged: unchanged,
          contentAt: (index) {
            measured.add(index);
            return cards[index];
          },
        );
        final reference = full(cards.length);
        expect(measured, expected);
        expect(next.rowHeights, reference.rowHeights);
        expect(next.rowOffsets, reference.rowOffsets);
        previous = next;
      }

      check(5, [4, 5, 6, 7]);
      cards[3] = const MovieCardContent(
        title: '更新',
        date: '2026-12-10',
        tags: ['高清'],
      );
      check(3, [2, 3, 4, 5, 6, 7]);
      cards.removeRange(4, 8);
      check(4, []);
    },
  );

  testWidgets('all tablet regions use the same three card widths', (
    tester,
  ) async {
    final c = await mount(tester, const Size(1280, 800));
    final context = tester.element(find.byType(ItemGrid));
    for (final (size, target) in [
      (MovieCardSize.small, 140.0),
      (MovieCardSize.medium, 180.0),
      (MovieCardSize.large, 240.0),
    ]) {
      await c.read(movieCardSizeProvider.notifier).select(size);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(MovieCard).first).width, target);
      for (final width in [580.0, 720.0, 1280.0]) {
        final metrics = MovieGridMetrics(
          context,
          width,
          size,
          contents: const [],
        );
        expect(metrics.cell, target, reason: 'region width $width');
        if (metrics.columns > 1) {
          expect(
            metrics.cell * metrics.columns +
                metrics.spacing * (metrics.columns - 1),
            closeTo(width - 32, .001),
          );
        }
      }
    }
  });

  testWidgets('number-only summaries show and announce their number once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await mount(tester, const Size(390, 844), numberAsTitle: true);
    final first = find.byType(MovieCard).first;
    expect(
      find.descendant(of: first, matching: find.text('TEST-0')),
      findsOneWidget,
    );
    expect(tester.getSemantics(first).label, 'TEST-0，2026-12-10，高清，字幕');
    expect(
      find.descendant(of: first, matching: find.text('2026-12-10')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
  Future<void> pinch(WidgetTester tester, {bool expand = true}) async {
    final box = tester.getRect(find.byType(MovieCard).first);
    final center = box.center;
    final a = await tester.startGesture(
      center - const Offset(35, 0),
      pointer: 1,
    );
    final b = await tester.startGesture(
      center + const Offset(35, 0),
      pointer: 2,
    );
    await b.moveTo(center + Offset(expand ? 75 : 12, 0));
    await tester.pumpAndSettle();
    await b.moveTo(center + Offset(expand ? 145 : 5, 0));
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
  }

  testWidgets('tablet densities match both orientations and persist', (
    tester,
  ) async {
    final c = await mount(tester, const Size(640, 960));
    expect(columns(tester), 3);
    for (final pair in [(MovieCardSize.small, 4), (MovieCardSize.large, 2)]) {
      await c.read(movieCardSizeProvider.notifier).select(pair.$1);
      await tester.pumpAndSettle();
      expect(columns(tester), pair.$2);
    }
    expect(c.read(preferencesProvider).getString('movieCardSize'), 'large');
    final other = ProviderContainer(
      overrides: [
        preferencesProvider.overrideWithValue(c.read(preferencesProvider)),
      ],
    );
    expect(other.read(movieCardSizeProvider), MovieCardSize.large);
    other.dispose();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });
  testWidgets('landscape uses 6, 4, 3 columns without overflow', (
    tester,
  ) async {
    final c = await mount(tester, const Size(960, 640));
    for (final pair in [
      (MovieCardSize.small, 6),
      (MovieCardSize.medium, 4),
      (MovieCardSize.large, 3),
    ]) {
      await c.read(movieCardSizeProvider.notifier).select(pair.$1);
      await tester.pumpAndSettle();
      expect(columns(tester), pair.$2);
      expect(tester.takeException(), isNull);
    }
    await tester.pump(const Duration(seconds: 3));
  });
  testWidgets('one pinch changes one step and preserves the target film', (
    tester,
  ) async {
    final c = await mount(tester, const Size(640, 960));
    await pinch(tester);
    expect(c.read(movieCardSizeProvider), MovieCardSize.large);
    expect(columns(tester), 2);
    await pinch(tester, expand: false);
    expect(c.read(movieCardSizeProvider), MovieCardSize.medium);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });
  for (final dark in [false, true]) {
    testWidgets(
      'borderless theme surface, fixed cover gap and colored tags dark=$dark',
      (tester) async {
        final c = await mount(tester, const Size(640, 960), dark: dark);
        await c
            .read(movieCardSizeProvider.notifier)
            .select(MovieCardSize.large);
        await tester.pumpAndSettle();
        final card = find.byType(MovieCard).first;
        final poster = find
            .descendant(of: card, matching: find.byType(AspectRatio))
            .first;
        final title = find.text('长片名在超过一行后渐隐并保持完整无障碍名称 0');
        expect(
          tester.getTopLeft(title).dy - tester.getBottomLeft(poster).dy,
          closeTo(6, .1),
        );
        final material = tester.widget<Material>(
          find.descendant(of: card, matching: find.byType(Material)).first,
        );
        expect(
          material.color,
          (dark ? AppTheme.dark : AppTheme.light).colors.background,
        );
        expect(material.shape, isNull);
        Color? fill(String text) =>
            (tester
                        .widget<DecoratedBox>(
                          find
                              .ancestor(
                                of: find.text(text).first,
                                matching: find.byType(DecoratedBox),
                              )
                              .first,
                        )
                        .decoration
                    as BoxDecoration)
                .color;
        expect(fill('高清'), isNot(fill('字幕')));
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('phone ignores pinch and remains two columns', (tester) async {
    final c = await mount(tester, const Size(400, 850));
    await pinch(tester);
    expect(c.read(movieCardSizeProvider), MovieCardSize.medium);
    expect(columns(tester), 2);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'single finger scroll remains available and pinch outside cards is ignored',
    (tester) async {
      final c = await mount(tester, const Size(640, 960));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(position.pixels, greaterThan(100));
      final a = await tester.startGesture(const Offset(3, 200), pointer: 1);
      final b = await tester.startGesture(const Offset(3, 300), pointer: 2);
      await b.moveTo(const Offset(3, 500));
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(c.read(movieCardSizeProvider), MovieCardSize.medium);
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('large text reduces density and keeps complete title semantics', (
    tester,
  ) async {
    await mount(tester, const Size(640, 960), textScale: 1.5);
    expect(columns(tester), 2);
    final title = tester.widget<Text>(find.text('长片名在超过一行后渐隐并保持完整无障碍名称 0'));
    expect(title.maxLines, 1);
    expect(title.softWrap, false);
    expect(title.overflow, TextOverflow.ellipsis);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });
}
