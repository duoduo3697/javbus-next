import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'javbus_test.dart' show fixture, page, body, client, FixtureAdapter;
import 'support.dart';

class SearchOptionsCatalog extends TestCatalogRepository {
  final calls = <(FeedQuery, int)>[];
  Completer<ContentPage>? pending;
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    calls.add((query, page));
    if (query.keyword == '迟到') return pending!.future;
    return ContentPage([
      for (var i = 0; i < 30; i++)
        CatalogItem(
          id: 'javbus:${query.kind.name}:$i',
          kind: query.kind,
          title: '${query.keyword}${query.kind.name}$i',
          subtitle: 'DEMO-$i',
          body: '',
          resourceTags: query.kind == ContentKind.movie
              ? const ['高清', '字幕']
              : const [],
        ),
    ], null);
  }
}

void main() {
  test(
    'list tags are explicit, survive detail and old/new summary JSON',
    () async {
      final source = fixture('list').replaceFirst(
        '<date>',
        '<div class="item-tag"><button>高清</button><button>字幕</button><button>今日新種</button></div><date>',
      );
      final store = MemoryStore();
      final transport = client(
        FixtureAdapter(
          (r) => body(r.uri.path == '/DEMO-001' ? fixture('detail') : source),
        ),
      );
      addTearDown(transport.close);
      final repo = JavbusCatalogRepository(store, client: transport);
      final items = (await repo.fetch(
        const FeedQuery(ContentKind.movie),
        0,
      )).items;
      expect(items.first.resourceTags, ['高清', '字幕']);
      expect(items.last.resourceTags, isEmpty);
      final detail = (await repo.load(items.first.id))!;
      expect(detail.resourceTags, ['高清', '字幕']);
      await store.visit(detail.id, 'movie', summary: detail);
      final cached = await JavbusCatalogRepository(
        store,
        client: transport,
      ).summary(detail.id);
      expect(cached!.resourceTags, ['高清', '字幕']);
      store.values['catalog-summary/${detail.id}'] = '{"title":"旧记录","subtitle":"DEMO-001","page":"https://www.javbus.com/DEMO-001"}';
      expect(
        (await JavbusCatalogRepository(
          store,
          client: transport,
        ).summary(detail.id))!.resourceTags,
        isEmpty,
      );
    },
  );

  test('movie requests explicitly override range for first page, pagination and actor profile without changing cookies', () async {
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.path.startsWith('/star/')
            ? fixture('actress')
            : r.uri.path == '/page/7'
            ? fixture('list').replaceAll('id="next"', 'id="last"')
            : fixture('list'),
      ),
    );
    final transport = client(adapter);
    addTearDown(transport.close);
    final origin = Uri.parse('https://www.javbus.com/');
    await transport.cookies.saveFromResponse(origin, [
      Cookie('existmag', 'mag')..path = '/',
    ]);
    var selected = MovieRange.magnet;
    final repo = JavbusCatalogRepository(
      MemoryStore(),
      client: transport,
      selectedRange: () => selected,
    );
    final first = await repo.fetch(const FeedQuery(ContentKind.movie), 0);
    expect(adapter.calls.last.headers['cookie'], contains('existmag=all'));
    await repo.fetch(
      const FeedQuery(ContentKind.movie),
      1,
      pageUrl: first.nextUrl,
    );
    expect(adapter.calls.last.headers['cookie'], contains('existmag=all'));
    await repo.fetch(
      const FeedQuery(ContentKind.movie, movieRange: MovieRange.magnet),
      0,
    );
    expect(adapter.calls.last.headers['cookie'], contains('existmag=mag'));
    final actor = await repo.load('javbus:actress:alpha');
    expect(actor!.actressInfo!.worksRange, MovieRange.magnet);
    expect(adapter.calls.last.headers['cookie'], contains('existmag=mag'));
    selected = MovieRange.all;
    await repo.load('javbus:actress:alpha');
    expect(adapter.calls.last.headers['cookie'], contains('existmag=all'));
    expect(
      (await transport.cookies.loadForRequest(origin)).single.value,
      'mag',
    );
  });

  test('actor search uses its own scoped endpoint, safe pagination and explicit empty states', () async {
    const keyword = '林间 A&B';
    final path = '/searchstar/$keyword';
    final source = fixture('actresses').replaceAll('/actresses/7', '$path/7');
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.path.endsWith('/7')
            ? source.replaceAll('id="next"', 'id="last"')
            : source,
      ),
    );
    final transport = client(adapter);
    addTearDown(transport.close);
    final repo = JavbusCatalogRepository(MemoryStore(), client: transport);
    const query = FeedQuery(ContentKind.actress, keyword: keyword);
    final first = await repo.fetch(query, 0);
    expect(adapter.calls.single.uri.pathSegments[1], keyword);
    expect(first.items.map((i) => i.id), [
      'javbus:actress:alpha',
      'javbus:actress:beta',
    ]);
    expect(first.items.first.coverUrl, isNotNull);
    await repo.fetch(query, 1, pageUrl: first.nextUrl);
    expect(adapter.calls.last.uri.pathSegments, ['searchstar', keyword, '7']);
    await expectLater(
      repo.fetch(
        query,
        1,
        pageUrl: Uri.parse('https://www.javbus.com/searchstar/其他/7'),
      ),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      JavbusParser.actresses(
        page('<h4>沒有您要的結果！</h4>', path: path, status: 404),
        0,
        keyword: keyword,
      ).items,
      isEmpty,
    );
    expect(
      () => JavbusParser.actresses(
        page('<h4>沒有您要的結果！</h4>', path: '/searchstar/其他', status: 404),
        0,
        keyword: keyword,
      ),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      JavbusParser.actresses(
        page(
          '<a class="avatar-box" href="/uncensored/star/a"><img title="范围外"></a>',
          path: path,
        ),
        0,
        keyword: keyword,
      ).items,
      isEmpty,
    );
  });

  testWidgets(
    'search tabs request lazily, retain scroll, invalidate old queries and drop late replies',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 892);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SearchOptionsCatalog();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(MemoryStore()),
            catalogProvider.overrideWithValue(repo),
          ],
          child: const JNextApp(initialLocation: '/search'),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> submit(String value) async {
        await tester.enterText(find.byType(EditableText), value);
        await tester.tap(find.byTooltip('提交搜索'));
        await tester.pumpAndSettle();
      }

      await submit('旧词');
      expect(repo.calls.map((c) => c.$1.kind), [ContentKind.movie]);
      final movieScroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ContentFeed),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      movieScroll.jumpTo(600);
      await tester.pumpAndSettle();
      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      expect(repo.calls.map((c) => c.$1.kind), [
        ContentKind.movie,
        ContentKind.actress,
      ]);
      await tester.tap(find.text('影片'));
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(2));
      expect(movieScroll.pixels, 600);
      await submit('新词');
      expect(repo.calls, hasLength(3));
      expect(find.text('旧词movie0'), findsNothing);
      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      expect(repo.calls.last.$1.keyword, '新词');
      expect(repo.calls, hasLength(4));
      repo.pending = Completer();
      await tester.enterText(find.byType(EditableText), '迟到');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pump();
      await submit('最终');
      repo.pending!.complete(const ContentPage([], null));
      await tester.pumpAndSettle();
      expect(find.text('最终actress0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'movie range defaults all, switches from page zero, is remembered and defers hidden search tab refresh',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SearchOptionsCatalog();
      final app = ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          localStoreProvider.overrideWithValue(MemoryStore()),
          catalogProvider.overrideWithValue(repo),
        ],
        child: const JNextApp(initialLocation: '/search'),
      );
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '范围');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pumpAndSettle();
      expect(repo.calls.single.$1.movieRange, MovieRange.all);
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ContentFeed),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      position().jumpTo(600);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ContentFeed)),
      );
      await container
          .read(movieRangeProvider.notifier)
          .select(MovieRange.magnet);
      await tester.pumpAndSettle();
      expect(repo.calls.last.$1.movieRange, MovieRange.magnet);
      expect(repo.calls.last.$2, 0);
      expect(position().pixels, 0);
      expect(prefs.getString('library.movieRange'), 'magnet');
      final saved = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(prefs)],
      );
      expect(saved.read(movieRangeProvider), MovieRange.magnet);
      saved.dispose();
      await tester.tap(find.text('演员'));
      await tester.pumpAndSettle();
      final count = repo.calls.length;
      await container.read(movieRangeProvider.notifier).select(MovieRange.all);
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(count));
      await tester.tap(find.text('影片'));
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(count + 1));
      expect(repo.calls.last.$1.movieRange, MovieRange.all);
      expect(position().pixels, 0);
      await tester.pumpWidget(const SizedBox());
      final restarted = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(restarted.dispose);
      expect(restarted.read(movieRangeProvider), MovieRange.all);
      expect(tester.takeException(), isNull);
    },
  );
}
