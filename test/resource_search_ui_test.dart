import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/resource_search/resource_search_models.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'resources_test.dart' show mount, ResourceRepository, movie, magnet;
import 'resource_search_test.dart' show SearchStub, candidate;

Future<void> reachResources(WidgetTester tester, {bool settle = true}) async {
  await tester.drag(find.byType(CustomScrollView), const Offset(0, -1900));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  testWidgets(
    'fallback only starts after confirmed primary empty, then only once',
    (tester) async {
      final original = Completer<List<MovieResource>>();
      final repo = ResourceRepository()..respond = () => original.future;
      final search = SearchStub();
      await mount(tester, repo, search: search);
      expect(search.calls, isEmpty);
      await reachResources(tester, settle: false);
      expect(search.calls, isEmpty);
      expect(find.bySemanticsLabel('正在加载资源'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byTooltip('重新加载资源'), findsNothing);
      original.complete([]);
      await tester.pumpAndSettle();
      expect(search.calls.map((r) => r.$1).toSet().length, 5);
      final before = search.calls.length;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(search.calls.length, before);
      expect(repo.calls, 1);
      final retry = find.byTooltip('重新加载资源');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(repo.calls, 2);
      expect(search.calls.length, before * 2);
    },
  );
  testWidgets('primary failure never triggers search', (tester) async {
    final repo = ResourceRepository()
      ..respond = () async => throw const CatalogFailure('failed');
    final search = SearchStub();
    await mount(tester, repo, search: search);
    await reachResources(tester);
    expect(search.calls, isEmpty);
    expect(find.text('资源加载失败'), findsOneWidget);
  });
  testWidgets('primary results and locally empty filter never trigger search', (
    tester,
  ) async {
    final repo = ResourceRepository()
      ..respond = () async => [
        const MovieResource(name: 'original', magnet: magnet),
      ];
    final search = SearchStub();
    await mount(tester, repo, search: search);
    await reachResources(tester);
    await tester.ensureVisible(find.text('字幕'));
    await tester.tap(find.widgetWithText(TextButton, '字幕'));
    await tester.pumpAndSettle();
    expect(find.text('没有符合条件的资源'), findsOneWidget);
    expect(find.byTooltip('重新加载资源'), findsNothing);
    expect(search.calls, isEmpty);
  });
  testWidgets('replacing movie ignores old empty completion', (tester) async {
    final original = Completer<List<MovieResource>>();
    final repo = ResourceRepository()..respond = () => original.future;
    final search = SearchStub();
    await mount(tester, repo, search: search);
    await reachResources(tester, settle: false);
    repo.respond = () async => [
      const MovieResource(name: 'new film', magnet: magnet),
    ];
    await mount(
      tester,
      repo,
      search: search,
      item: const CatalogItem(
        id: 'javbus:movie:OTHER-002',
        kind: ContentKind.movie,
        movieCode: 'OTHER-002',
        title: 'other',
        subtitle: '',
        body: '',
      ),
    );
    original.complete([]);
    await tester.pumpAndSettle();
    expect(search.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets('late fallback cannot update a disposed detail', (tester) async {
    final pending = Completer<ResourceSearchPage>();
    final repo = ResourceRepository()..respond = () async => [];
    final search = SearchStub()..respond = (s, u) => pending.future;
    await mount(tester, repo, search: search);
    await reachResources(tester, settle: false);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    pending.complete(ResourceSearchPage([candidate(ResourceSite.u9)]));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'scroll near resource end loads once per drag, not at related content',
    (tester) async {
      final repo = ResourceRepository()..respond = () async => [];
      final search = SearchStub()
        ..respond = (site, uri) async => ResourceSearchPage(
          [
            candidate(
              site,
              id: uri.queryParameters['p'] ?? 'first',
              title: '${movie().movieCode} sample',
              magnet: 'magnet:?xt=urn:btih:${'a' * 40}',
            ),
          ],
          next: uri.replace(
            queryParameters: {...uri.queryParameters, 'p': '2'},
          ),
        );
      await mount(tester, repo, search: search, relatedAfter: true);
      await reachResources(tester);
      final before = search.calls.length;
      await tester.pumpAndSettle();
      expect(search.calls.length, before);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(search.calls.length, greaterThan(before));
      final after = search.calls.length;
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(search.calls.length, after);
    },
  );
  testWidgets(
    'header button retries only failed reads and preserves loaded rows',
    (tester) async {
      var fail = true;
      final repo = ResourceRepository()..respond = () async => [];
      final search = SearchStub()
        ..respond = (site, uri) async {
          if (site == ResourceSite.kitty && fail) {
            throw const CatalogFailure('failed');
          }
          return ResourceSearchPage([
            candidate(site, title: '${movie().movieCode} sample'),
          ]);
        };
      await mount(tester, repo, search: search);
      await reachResources(tester);
      final before = search.calls.length;
      expect(before, 5);
      fail = false;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(search.calls.length, before);
      final retry = find.byTooltip('重新加载资源');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(search.calls.length, before + 1);
      expect(search.calls.last.$1, ResourceSite.kitty);
      expect(repo.calls, 1);
      expect(find.textContaining('来源'), findsNothing);
    },
  );
  for (final size in [
    const Size(360, 800),
    const Size(800, 360),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'resource rows fit $size dark=$dark at large font without source controls',
        (tester) async {
          final repo = ResourceRepository()..respond = () async => [];
          final search = SearchStub()
            ..respond = (s, u) async {
              if (s == ResourceSite.u9) {
                throw const CatalogFailure('source denied');
              }
              return ResourceSearchPage([
                candidate(s, title: '${movie().movieCode} virtual resource'),
              ]);
            };
          await mount(
            tester,
            repo,
            search: search,
            size: size,
            dark: dark,
            scale: 1.6,
          );
          await reachResources(tester);
          await tester.scrollUntilVisible(find.text('部分资源加载失败'), 200);
          expect(find.textContaining('个来源'), findsNothing);
          expect(find.text('继续查找'), findsNothing);
          expect(find.text('扩大搜索'), findsNothing);
          expect(search.calls.length, 5);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
