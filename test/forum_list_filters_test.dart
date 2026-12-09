import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/forum_preferences.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_tag.dart';

import 'forum_live_test.dart' show listFixture;
import 'javbus_test.dart' show page, body, client, FixtureAdapter;
import 'support.dart';

class FilterCatalog extends TestCatalogRepository {
  final calls = <FeedQuery>[];
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    calls.add(query);
    return ContentPage(
      query.digestOnly && query.pollsOnly
          ? []
          : [
              CatalogItem(
                id: 'javbus:post:${query.pinnedOnly ? 900 : 101}',
                kind: ContentKind.post,
                title: query.pinnedOnly ? '虚构置顶内容' : '虚构筛选结果',
                subtitle: '作者',
                body: '',
                board: query.board,
                category: query.filter,
                pinned: query.pinnedOnly,
              ),
            ],
      null,
    );
  }
}

void main() {
  test('native list combinations carry cumulative sort and activity seconds through pagination', () async {
    final adapter = FixtureAdapter(
      (r) => body(
        listFixture(
          filter: '交流',
          second: r.uri.queryParameters['page'] == '2',
          next: r.uri.queryParameters['page'] != '2',
        ).replaceAll('&orderby=dateline', ''),
      ),
    );
    final transport = client(adapter);
    addTearDown(transport.close);
    final repo = JavbusForumRepository(transport);
    for (final order in ForumOrder.values) {
      for (final activity in ForumActivity.values) {
        final query = FeedQuery(
          ContentKind.post,
          board: ForumBoard.discussion,
          filter: '交流',
          order: order,
          activity: activity,
          digestOnly: true,
          pollsOnly: true,
        );
        final first = await repo.fetch(query, 0);
        final parameters = adapter.calls.last.uri.queryParameters;
        expect(parameters['orderby'], order.siteValue);
        expect(parameters['dateline'], activity.seconds?.toString());
        expect(parameters['typeid'], '7');
        expect(parameters['digest'], '1');
        expect(parameters['specialtype'], 'poll');
        expect(first.nextUrl!.queryParameters['digest'], '1');
        expect(first.nextUrl!.queryParameters['specialtype'], 'poll');
        await repo.fetch(query, 1, pageUrl: first.nextUrl);
        expect(
          adapter.calls.last.uri.queryParameters['dateline'],
          activity.seconds?.toString(),
        );
      }
    }
    expect(ForumActivity.month.seconds, 30 * 86400);
    expect(ForumActivity.quarter.seconds, 92 * 86400);
  });

  test('changed or conflicting pagination conditions are rejected, identical native duplicates accepted', () {
    const query = FeedQuery(
      ContentKind.post,
      board: ForumBoard.discussion,
      filter: '交流',
      order: ForumOrder.views,
      activity: ForumActivity.week,
      digestOnly: true,
      pollsOnly: true,
    );
    final uri = Uri.parse(
      'https://www.javbus.com/forum/forum.php?mod=forumdisplay&fid=2&filter=typeid&typeid=7&orderby=views&dateline=604800&digest=1&specialtype=poll',
    );
    expect(JavbusForumParser.matchesBoard(uri, query), isTrue);
    expect(
      JavbusForumParser.matchesBoard(Uri.parse('$uri&orderby=views'), query),
      isTrue,
    );
    for (final change in [
      {'fid': '36'},
      {'typeid': '8'},
      {'orderby': 'replies'},
      {'dateline': '86400'},
      {'digest': '0'},
      {'specialtype': 'reward'},
      {'filter': 'hot'},
    ]) {
      expect(
        JavbusForumParser.matchesBoard(
          uri.replace(queryParameters: {...uri.queryParameters, ...change}),
          query,
        ),
        isFalse,
      );
    }
    final valid = listFixture(filter: '交流').replaceAll('&orderby=dateline', '');
    expect(
      JavbusForumParser.listing(
        page(valid, path: '${uri.path}?${uri.query}'),
        query,
        0,
      ).nextUrl!.queryParameters['dateline'],
      '604800',
    );
    for (final extra in [
      '&digest=0',
      '&specialtype=reward',
      '&orderby=views&orderby=replies',
    ]) {
      expect(
        () => JavbusForumParser.listing(
          page(
            valid.replaceFirst('&page=2', '$extra&page=2'),
            path: '${uri.path}?${uri.query}',
          ),
          query,
          0,
        ),
        throwsA(isA<CatalogFailure>()),
      );
    }
    expect(
      JavbusForumParser.listing(
        page(
          '<div id="threadlist">本版塊或指定的範圍內尚無主題</div>',
          path: '${uri.path}?${uri.query}',
        ),
        query,
        0,
      ).items,
      isEmpty,
    );
  });

  test(
    'new filters persist per board and old preferences remain compatible',
    () async {
      SharedPreferences.setMockInitialValues({
        'forum.36': '{"filter":"已上车","order":"updated"}',
      });
      final prefs = await SharedPreferences.getInstance();
      final first = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(prefs)],
      );
      await first
          .read(forumPreferencesProvider.notifier)
          .select(
            ForumBoard.discussion,
            const ForumPreference(
              filter: '交流',
              order: ForumOrder.views,
              activity: ForumActivity.quarter,
              digestOnly: true,
              pollsOnly: true,
            ),
          );
      first.dispose();
      final next = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(next.dispose);
      final saved = next.read(forumPreferencesProvider);
      expect(saved[ForumBoard.discussion]!.extraCount, 3);
      expect(saved[ForumBoard.discussion]!.order, ForumOrder.views);
      expect(saved[ForumBoard.discussion]!.activity, ForumActivity.quarter);
      expect(saved[ForumBoard.help]!.extraCount, 0);
      expect(saved[ForumBoard.help]!.filter, '已上车');
      expect(saved[ForumBoard.help]!.order, ForumOrder.updated);
    },
  );

  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'filter draft, apply once, dismiss and clear preserve category, sort and pins at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({
          'forum.2': '{"filter":"交流","order":"views"}',
        });
        final prefs = await SharedPreferences.getInstance();
        final repo = FilterCatalog();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              preferencesProvider.overrideWithValue(prefs),
              localStoreProvider.overrideWithValue(MemoryStore()),
              catalogProvider.overrideWithValue(repo),
            ],
            child: const JNextApp(initialLocation: '/forum'),
          ),
        );
        await tester.pumpAndSettle();
        int reads() => repo.calls
            .where((q) => q.board == ForumBoard.discussion && !q.pinnedOnly)
            .length;
        int pins() => repo.calls
            .where((q) => q.board == ForumBoard.discussion && q.pinnedOnly)
            .length;
        final initialReads = reads(), initialPins = pins();
        expect(find.text('建议'), findsOneWidget);
        expect(find.byTooltip('选择分类'), findsNothing);
        expect(find.byTooltip('选择排序'), findsNothing);
        Future<void> open() async {
          await tester.tap(find.byTooltip('筛选帖子'));
          await tester.pumpAndSettle();
          final sheet = tester.element(find.text('筛选帖子'));
          expect(
            Navigator.of(sheet),
            same(Navigator.of(sheet, rootNavigator: true)),
          );
        }

        await open();
        await tester.tap(find.text('重置').last);
        await tester.pumpAndSettle();
        expect(find.text('全部分类'), findsOneWidget);
        await tester.tap(find.byTooltip('关闭筛选面板'));
        await tester.pumpAndSettle();
        expect(reads(), initialReads);
        await open();
        await tester.ensureVisible(find.text('近一周'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('近一周'));
        await tester.pumpAndSettle();
        expect(reads(), initialReads);
        await tester.tap(find.byTooltip('关闭筛选面板'));
        await tester.pumpAndSettle();
        expect(reads(), initialReads);
        await open();
        await tester.ensureVisible(find.text('近一周'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('近一周'));
        await tester.ensureVisible(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SwitchListTile));
        await tester.ensureVisible(find.text('投票'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('投票'));
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
        expect(reads(), initialReads + 1);
        expect(pins(), initialPins);
        final selected = repo.calls.lastWhere(
          (q) => q.board == ForumBoard.discussion && !q.pinnedOnly,
        );
        expect(selected.filter, '交流');
        expect(selected.order, ForumOrder.views);
        expect(selected.activity, ForumActivity.week);
        expect(selected.digestOnly && selected.pollsOnly, isTrue);
        await tester.ensureVisible(find.text('清除额外筛选'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('清除额外筛选'));
        await tester.pumpAndSettle();
        expect(reads(), initialReads + 2);
        expect(pins(), initialPins);
        expect(repo.calls.last.filter, '交流');
        expect(repo.calls.last.order, ForumOrder.views);
        expect(repo.calls.last.activity, ForumActivity.all);
        await open();
        await tester.ensureVisible(find.text('近一天'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('近一天'));
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('近一天').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部时间'));
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
        expect(repo.calls.last.activity, ForumActivity.all);
        expect(pins(), initialPins);
        await open();
        await tester.ensureVisible(find.text('日本'));
        await tester.tap(find.text('日本'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('回复最多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('回复最多'));
        final beforeApply = reads();
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
        expect(reads(), beforeApply + 1);
        expect(repo.calls.last.filter, '日本');
        expect(repo.calls.last.order, ForumOrder.replies);
        await open();
        await tester.tap(find.text('重置').last);
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
        expect(repo.calls.last.filter, isNull);
        expect(repo.calls.last.order, ForumOrder.published);
        expect(find.byType(ContentTag), findsNothing);
        await tester.tap(find.text('建议'));
        await tester.pumpAndSettle();
        await open();
        expect(find.byTooltip('选择分类'), findsNothing);
        expect(find.text('排序'), findsOneWidget);
        await tester.tap(find.byTooltip('关闭筛选面板'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
