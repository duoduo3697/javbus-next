import 'dart:async';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/profile/settings_pages.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';
import 'package:material_ui/material_ui.dart';

class HistoryCatalog extends TestCatalogRepository {
  HistoryCatalog({this.kind = ContentKind.movie});
  final ContentKind kind;
  late final items = List.generate(
    6,
    (i) => CatalogItem(
      id: 'javbus:${kind.name}:$i',
      kind: kind,
      title: '${kind == ContentKind.movie ? '影片' : '帖子'} $i',
      subtitle: '',
      body: '',
      resourceTags: i == 0 ? ['高清'] : [],
    ),
  );
  int batchReads = 0;
  @override
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  }) async {
    batchReads++;
    return items.where((item) => ids.contains(item.id)).toList();
  }

  @override
  Future<CatalogItem?> summary(String id) =>
      throw StateError('Use the local batch read');
}

class _PendingHistoryCatalog extends TestCatalogRepository {
  var pending = Completer<List<CatalogItem>>();
  @override
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  }) => pending.future;
}

void main() {
  testWidgets(
    'history waits on first read, retains titles during refresh and falls back on failure',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = MemoryStore(), catalog = _PendingHistoryCatalog();
      await store.visit('javbus:movie:DEMO-001', 'movie');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(store),
            catalogProvider.overrideWithValue(catalog),
          ],
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
            home: const Scaffold(body: HistoryList(kind: 'movie')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(MovieCard), findsNothing);
      catalog.pending.complete(const [
        CatalogItem(
          id: 'javbus:movie:DEMO-001',
          kind: ContentKind.movie,
          title: '已有标题',
          subtitle: '',
          body: '',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('已有标题'), findsOneWidget);
      catalog.pending = Completer<List<CatalogItem>>();
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(HistoryList)),
      );
      scope.invalidate(browsingProvider('movie'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(find.text('已有标题'), findsOneWidget);
        expect(find.text('内容不可用'), findsNothing);
      }
      catalog.pending.completeError(StateError('unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('内容不可用'), findsOneWidget);
      expect(find.byTooltip('历史操作'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final kind in [ContentKind.movie, ContentKind.post]) {
    final label = kind == ContentKind.movie ? '影片' : '帖子';
    testWidgets(
      '$kind history measures and renders one batch of local summaries',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = MemoryStore(), catalog = HistoryCatalog(kind: kind);
        for (final item in catalog.items.reversed) {
          await store.visit(item.id, kind.name);
        }
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localStoreProvider.overrideWithValue(store),
              preferencesProvider.overrideWithValue(prefs),
              catalogProvider.overrideWithValue(catalog),
            ],
            child: MaterialApp(
              theme: AppTheme.material(AppTheme.light),
              builder: (_, child) =>
                  FTheme(data: AppTheme.light, child: child!),
              home: Scaffold(body: HistoryList(kind: kind.name)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(catalog.batchReads, 1);
        expect(find.text('$label 0'), findsOneWidget);
        if (kind == ContentKind.movie) {
          expect(find.text('高清'), findsOneWidget);
          for (final item in catalog.items) {
            expect(
              find.descendant(
                of: find.byKey(ValueKey(item.id)),
                matching: find.textContaining('浏览于'),
              ),
              findsOneWidget,
            );
          }
        } else {
          expect(find.textContaining('浏览于'), findsNothing);
        }
        await tester.tap(find.byTooltip('历史操作').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('从历史移除'));
        await tester.pumpAndSettle();
        expect(find.text('$label 0'), findsNothing);
        expect(catalog.batchReads, 2);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final size in const [
    Size(412, 892),
    Size(892, 412),
    Size(800, 1280),
    Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets('mixed card rows fit actual content at $size dark=$dark', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final theme = dark ? AppTheme.dark : AppTheme.light;
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final labels = ValueNotifier(true);
        addTearDown(labels.dispose);
        late MovieGridMetrics metrics;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.material(theme),
              builder: (_, child) => FTheme(data: theme, child: child!),
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: Scaffold(
                  body: ValueListenableBuilder(
                    valueListenable: labels,
                    builder: (context, showLabels, _) => LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = MovieGridMetrics(
                          context,
                          constraints.maxWidth,
                          MovieCardSize.medium,
                          contents: const [],
                        ).columns;
                        final contents = [
                          for (var i = 0; i < columns * 4; i++)
                            MovieCardContent(
                              title: '影片 $i',
                              code: i ~/ columns == 2
                                  ? 'VERY-LONG-CODE-1234567890'
                                  : null,
                              date: i ~/ columns == 2 ? '2026-12-14' : null,
                              tags: showLabels && i == columns
                                  ? const ['高清', '字幕', '较长类型标签', 'DB']
                                  : const [],
                              history: i ~/ columns == 3
                                  ? '浏览于 2026-12-14 15:30'
                                  : null,
                            ),
                        ];
                        metrics = MovieGridMetrics(
                          context,
                          constraints.maxWidth,
                          MovieCardSize.medium,
                          contents: contents,
                        );
                        return CustomScrollView(
                          controller: scroll,
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.all(16),
                              sliver: SliverGrid.builder(
                                gridDelegate: metrics.delegate,
                                itemCount: contents.length,
                                itemBuilder: (_, i) => MovieCard(
                                  key: ValueKey('card-$i'),
                                  id: 'film-$i',
                                  content: contents[i],
                                  poster: ColoredBox(
                                    key: ValueKey('poster-$i'),
                                    color: theme.colors.muted,
                                  ),
                                  onTap: () {},
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final columns = metrics.columns;
        final plainHeight = metrics.rowHeights.first;
        final taggedHeight = metrics.rowHeights[1];
        final metadataHeight = metrics.rowHeights[2];
        expect(taggedHeight, greaterThanOrEqualTo(plainHeight));
        // Metadata reserves at least 48dp, keeping actions reachable and rows aligned.
        // Every following row starts 12dp after that measured card band.
        for (var row = 0; row < 3; row++) {
          scroll.jumpTo(
            (16 + metrics.rowOffsets[row + 1] - size.height / 2).clamp(
              0,
              scroll.position.maxScrollExtent,
            ),
          );
          await tester.pumpAndSettle();
          var bottom = 0.0;
          for (var i = row * columns; i < (row + 1) * columns; i++) {
            final card = find.byKey(ValueKey('card-$i'), skipOffstage: false);
            for (final text
                in find
                    .descendant(of: card, matching: find.byType(Text))
                    .evaluate()) {
              bottom = math.max(
                bottom,
                tester
                    .getBottomRight(
                      find.byElementPredicate(
                        (e) => e == text,
                        skipOffstage: false,
                      ),
                    )
                    .dy,
              );
            }
            for (final tag
                in find
                    .descendant(
                      of: card,
                      matching: find.byType(ContentTag, skipOffstage: false),
                      skipOffstage: false,
                    )
                    .evaluate()) {
              bottom = math.max(
                bottom,
                tester
                    .getBottomRight(
                      find.byElementPredicate(
                        (e) => e == tag,
                        skipOffstage: false,
                      ),
                    )
                    .dy,
              );
            }
          }
          final nextTop = tester
              .getTopLeft(
                find.byKey(
                  ValueKey('card-${(row + 1) * columns}'),
                  skipOffstage: false,
                ),
              )
              .dy;
          final cardBottom = tester
              .getBottomRight(
                find.byKey(
                  ValueKey('card-${row * columns}'),
                  skipOffstage: false,
                ),
              )
              .dy;
          expect(bottom, lessThanOrEqualTo(cardBottom + 1));
          expect(nextTop - cardBottom, inInclusiveRange(12.0, 13.01));
        }
        labels.value = false;
        await tester.pumpAndSettle();
        expect(metrics.rowHeights[0], plainHeight);
        expect(metrics.rowHeights[1], plainHeight);
        expect(metrics.rowHeights[2], metadataHeight);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
