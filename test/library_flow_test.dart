import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/library/movie_gallery.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/catalog_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

CatalogItem movie(
  int index, {
  bool details = false,
  List<MovieImage> images = const [],
}) => CatalogItem(
  id: 'javbus:movie:DEMO-$index',
  kind: ContentKind.movie,
  title: '虚构真实协议影片 $index',
  subtitle: 'DEMO-$index',
  body: '',

  pageUrl: 'https://www.javbus.com/DEMO-$index',
  movieInfo: details
      ? MovieInfo(
          fields: const {'时长': '120 分钟'},
          performers: const ['虚构人物'],
          images: images,
        )
      : null,
);

class FlowRepository extends TestCatalogRepository {
  bool failDetail = true;
  List<MovieImage> images = const [];
  final queries = <String, Completer<ContentPage>>{};
  final seenUrls = <Uri?>[];
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    if (query.kind != ContentKind.movie) {
      return super.fetch(query, page, pageUrl: pageUrl);
    }
    seenUrls.add(pageUrl);
    if (query.keyword.isNotEmpty) {
      return queries
          .putIfAbsent(query.keyword, Completer<ContentPage>.new)
          .future;
    }
    return ContentPage(
      [for (var i = page * 8; i < (page + 1) * 8; i++) movie(i)],
      page == 0 ? 1 : null,
      nextUrl: page == 0 ? Uri.parse('https://www.javbus.com/page/7') : null,
    );
  }

  @override
  Future<CatalogItem?> load(String id) async {
    if (failDetail) {
      failDetail = false;
      throw const CatalogFailure('详情请求失败，请重试');
    }
    return movie(int.parse(id.split('-').last), details: true, images: images);
  }

  @override
  Future<CatalogItem?> summary(String id) async =>
      movie(int.parse(id.split('-').last));
}

Future<void> launch(
  WidgetTester tester,
  FlowRepository repository,
  MemoryStore store,
) async {
  tester.view.physicalSize = const Size(412, 892);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(repository),
      ],
      child: const JNextApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'detail preview uses the full source instead of the small thumbnail',
    (tester) async {
      final repo = FlowRepository()
        ..failDetail = false
        ..images = const [
          MovieImage(
            'https://images.example.test/tiny.jpg',
            'https://images.example.test/full.jpg',
          ),
        ];
      await launch(tester, repo, MemoryStore());
      await tester.tap(find.byType(ItemCard).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('预览图'), 200);
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<CatalogImage>(find.byType(CatalogImage))
            .map((image) => image.url),
        contains('https://images.example.test/full.jpg'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search return releases keyboard focus and same keyword can be submitted again',
    (tester) async {
      final repo = FlowRepository()..failDetail = false;
      await launch(tester, repo, MemoryStore());
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'sample');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pump();
      repo.queries['sample']!.complete(ContentPage([movie(1)], null));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse,
      );
      await tester.tap(find.byType(ItemCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse,
      );
      final calls = repo.seenUrls.length;
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pumpAndSettle();
      expect(repo.seenUrls.length, calls + 1);
    },
  );
  testWidgets('gallery allows horizontal paging at normal zoom', (
    tester,
  ) async {
    const item = CatalogItem(
      id: 'javbus:movie:DEMO-1',
      kind: ContentKind.movie,
      title: '虚构预览',
      subtitle: '',
      body: '',

      pageUrl: 'https://www.javbus.com/DEMO-1',
      movieInfo: MovieInfo(
        images: [
          MovieImage(
            'https://images.example.test/1.jpg',
            'https://images.example.test/1.jpg',
          ),
          MovieImage(
            'https://images.example.test/2.jpg',
            'https://images.example.test/2.jpg',
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.material(AppTheme.light),
          home: FTheme(
            data: AppTheme.light,
            child: const MovieGallery(item: item, initialIndex: 0),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-650, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'real detail retry, guest favorite, history and source scroll survive navigation',
    (tester) async {
      final repo = FlowRepository();
      final store = MemoryStore();
      await launch(tester, repo, store);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position
          .pixels;
      expect(position, greaterThan(0));
      final card = tester.widget<ItemCard>(
        find.byType(ItemCard).hitTestable().first,
      );
      await tester.tap(find.byType(ItemCard).hitTestable().first);
      await tester.pumpAndSettle();
      expect(find.text('加载失败，下拉重试'), findsOneWidget);
      expect(await store.history('movie'), isEmpty);
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      expect(find.text('时长'), findsOneWidget);
      expect(find.text('120 分钟'), findsOneWidget);
      expect(await store.history('movie'), [card.item.id]);
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      expect(await store.favorites(owner: 'javbus:guest'), {card.item.id});
      expect(await store.favorites(owner: 'mock:guest'), isEmpty);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).last)
            .position
            .pixels,
        closeTo(position, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'replaced search drops late responses and keeps current input and empty state',
    (tester) async {
      final repo = FlowRepository();
      await launch(tester, repo, MemoryStore());
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'old');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pump();
      await tester.enterText(find.byType(EditableText), 'new');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pump();
      repo.queries['new']!.complete(const ContentPage([], null));
      await tester.pumpAndSettle();
      repo.queries['old']!.complete(ContentPage([movie(99)], null));
      await tester.pumpAndSettle();
      expect(find.text('这里还没有内容\n试试其他关键词吧'), findsOneWidget);
      expect(find.text('虚构真实协议影片 99'), findsNothing);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'new',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
