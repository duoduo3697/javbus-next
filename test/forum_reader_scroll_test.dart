import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'forum_live_test.dart' show threadFixture;
import 'javbus_test.dart' show page;
import 'support.dart';

const _id = 'javbus:post:101';
const _frame = Duration(milliseconds: 16);
const _held = ValueKey('reader-held-frame');

class _Pages implements ForumReadRepository, ForumSnapshots {
  final calls = <int>[];
  final reads = <int>[];
  final snapshots = <int, ForumThreadPage>{};
  final pending = <int, Completer<ForumThreadPage>>{};

  Completer<ForumThreadPage> delay(int number) =>
      pending[number] = Completer<ForumThreadPage>();

  ForumThreadPage make(int number, {int count = 70}) {
    final text = List.generate(
      count,
      (i) => '<p>第 $number 页的第 $i 段</p>',
    ).join();
    final markup = threadFixture(second: number > 1, next: false)
        .replaceAllMapped(RegExp(r'202(?![0-9])'), (_) => '${200 + number}')
        .replaceFirst(RegExp(r'<p>[\s\S]*?</td>'), '$text</td>');
    return JavbusForumParser.thread(
      page(
        markup,
        path: '/forum/forum.php?mod=viewthread&tid=101&page=$number',
      ),
      _id,
    );
  }

  int number(Uri? uri) => int.parse(uri?.queryParameters['page'] ?? '1');

  @override
  Future<ForumThreadPage?> cachedThread(String id, {Uri? pageUrl}) async {
    reads.add(number(pageUrl));
    return snapshots[number(pageUrl)];
  }

  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) async {
    final n = number(pageUrl);
    calls.add(n);
    return pending[n]?.future ?? make(n);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<RemotePostReaderState> _open(
  WidgetTester tester,
  _Pages site, {
  int block = -1,
  int number = 3,
  MemoryStore? records,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(412, 892);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = records ?? MemoryStore();
  store.values['forum-reading/$_id'] = jsonEncode({
    'pid': '${200 + number}',
    'block': block,
    'offset': 0,
    'page': JavbusForumParser.threadUri(_id, page: number).toString(),
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        forumReadRepositoryProvider.overrideWithValue(site),
        catalogProvider.overrideWithValue(TestCatalogRepository()),
      ],
      child: const JNextApp(initialLocation: '/post/$_id'),
    ),
  );
  final view = find.byType(RemotePostReader);
  for (var i = 0; i < 100; i++) {
    await tester.pump(_frame);
    if (view.evaluate().isEmpty) continue;
    final state = tester.state<RemotePostReaderState>(view);
    if (!state.restoring) {
      await tester.pump(_frame);
      return state;
    }
  }
  fail('reader did not present the restored page');
}

void main() {
  testWidgets(
    'middle page has no title and pulling at its edge has one loader',
    (tester) async {
      final site = _Pages();
      final previous = site.delay(2);
      final state = await _open(tester, site);
      expect(site.calls, [3]);
      expect(find.text('虚构讨论标题'), findsNothing);
      final drag = await tester.startGesture(const Offset(190, 200));
      await drag.moveBy(const Offset(0, 60));
      await tester.pump(_frame);
      await drag.moveBy(const Offset(0, 170));
      await tester.pump(_frame);
      expect(site.calls, [3, 2]);
      expect(find.text('虚构讨论标题'), findsNothing);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final floor = find.byKey(state.keys['203:-1']!);
      final before = tester.getTopLeft(floor).dy;
      previous.complete(site.make(2));
      await tester.pump(_frame);
      await tester.pump(_frame);
      expect(state.restoring, isFalse);
      expect(find.byKey(_held), findsNothing);
      expect(tester.getTopLeft(floor).dy, closeTo(before, 1));
      await drag.moveBy(const Offset(0, 75));
      await tester.pump(_frame);
      expect(tester.getTopLeft(floor).dy, closeTo(before + 75, 1));
      await drag.up();
      await tester.pumpAndSettle();
      expect(site.calls, [3, 2]);
      expect(find.text('虚构讨论标题'), findsNothing);
      expect(state.reader.previous!.queryParameters['page'], '1');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live response during a drag never freezes or rewinds the reader',
    (tester) async {
      final site = _Pages();
      site.snapshots[3] = site.make(3);
      final fresh = site.delay(3);
      final state = await _open(tester, site, block: 30);
      final drag = await tester.startGesture(const Offset(190, 560));
      await drag.moveBy(const Offset(0, -80));
      await tester.pump(_frame);
      final before = state.scroll.offset;
      fresh.complete(site.make(3, count: 72));
      for (var i = 0; i < 4; i++) {
        await tester.pump(_frame);
        expect(find.byKey(_held), findsNothing);
        expect(state.restoring, isFalse);
        await drag.moveBy(const Offset(0, -40));
      }
      final end = state.scroll.offset;
      expect(end, closeTo(before + 160, 1));
      await drag.up();
      await tester.pumpAndSettle();
      expect(state.scroll.offset, closeTo(end, 1));
      expect(state.reader.floors.single.content.length, 72);
      expect(site.calls, [3]);
    },
  );

  testWidgets('cache verification during a fling does not stop its velocity', (
    tester,
  ) async {
    final site = _Pages();
    site.snapshots[3] = site.make(3);
    final fresh = site.delay(3);
    final state = await _open(tester, site, block: 24);
    await tester.fling(find.byKey(state.viewport), const Offset(0, -250), 1700);
    await tester.pump(_frame);
    final before = state.scroll.offset;
    fresh.complete(site.make(3));
    for (var i = 0; i < 5; i++) {
      await tester.pump(_frame);
      expect(find.byKey(_held), findsNothing);
      expect(state.restoring, isFalse);
    }
    expect(state.scroll.offset, greaterThan(before + 45));
    await tester.pumpAndSettle();
    expect(state.reader.loading, isFalse);
  });

  testWidgets(
    'a cached preceding page grows above the viewport before the network returns',
    (tester) async {
      final site = _Pages();
      site.snapshots[2] = site.make(2);
      final previous = site.delay(2);
      final state = await _open(tester, site, block: 9);
      expect(site.calls, [3]);
      final drag = await tester.startGesture(const Offset(190, 200));
      await drag.moveBy(const Offset(0, 45));
      await tester.pump(_frame);
      await drag.moveBy(const Offset(0, 35));
      await tester.pump(_frame);
      expect(state.scroll.position.extentBefore, greaterThan(120));
      expect(site.reads, [3, 2]);
      expect(site.calls, [3, 2]);
      expect(state.reader.floors.map((f) => f.id), ['202', '203']);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('虚构讨论标题'), findsNothing);
      final top = state.scroll.offset;
      previous.complete(site.make(2, count: 80));
      await tester.pump(_frame);
      await drag.moveBy(const Offset(0, 45));
      await tester.pump(_frame);
      expect(state.scroll.offset, closeTo(top - 45, 1));
      await drag.up();
      await tester.pumpAndSettle();
      expect(state.reader.floors.first.content.length, 80);
      expect(site.calls, [3, 2]);
    },
  );

  testWidgets(
    'an edge reached while validating is served once after the drag',
    (tester) async {
      final site = _Pages();
      site.snapshots[3] = site.make(3);
      final current = site.delay(3);
      final state = await _open(tester, site);
      final drag = await tester.startGesture(const Offset(180, 180));
      await drag.moveBy(const Offset(0, 80));
      await tester.pump(_frame);
      await drag.moveBy(const Offset(0, 100));
      current.complete(site.make(3));
      await tester.pump(_frame);
      expect(site.calls, [3]);
      expect(find.byKey(_held), findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(site.calls, [3, 2]);
      expect(state.reader.previous!.queryParameters['page'], '1');
      expect(find.text('虚构讨论标题'), findsNothing);
      state.scroll.jumpTo(state.scroll.position.minScrollExtent);
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(state.viewport), const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(site.calls, [3, 2, 1]);
      expect(state.reader.previous, isNull);
      expect(state.reader.floors.map((r) => r.id), ['201', '202', '203']);
      await tester.tap(find.byTooltip('回到首楼'));
      await tester.pumpAndSettle();
      expect(find.text('虚构讨论标题').hitTestable(), findsOneWidget);
      expect(state.scroll.position.extentBefore, 0);
      expect(site.calls, [3, 2, 1]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('snapshot failure never replays the old reading position', (
    tester,
  ) async {
    final site = _Pages();
    site.snapshots[3] = site.make(3);
    final fresh = site.delay(3);
    final state = await _open(tester, site, block: 30);
    await tester.drag(find.byKey(state.viewport), const Offset(0, -240));
    await tester.pumpAndSettle();
    final before = state.scroll.offset;
    fresh.completeError(const CatalogNetworkFailure('暂时离线'));
    await tester.pumpAndSettle();
    expect(state.scroll.offset, closeTo(before, 1));
    expect(state.reader.floors.single.id, '203');
    expect(state.restoring, isFalse);
  });

  testWidgets('access denial removes the cached text even during a drag', (
    tester,
  ) async {
    final site = _Pages();
    site.snapshots[3] = site.make(3);
    final fresh = site.delay(3);
    final state = await _open(tester, site, block: 30);
    final drag = await tester.startGesture(const Offset(180, 510));
    await drag.moveBy(const Offset(0, -100));
    await tester.pump(_frame);
    fresh.completeError(const CatalogAccessFailure('无权读取'));
    await tester.pump(_frame);
    await tester.pump(_frame);
    expect(state.reader.item, isNull);
    expect(find.byKey(_held), findsNothing);
    expect(find.textContaining('第 3 页的第'), findsNothing);
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a mismatched previous snapshot is never inserted', (
    tester,
  ) async {
    final site = _Pages();
    site.snapshots[2] = site.make(1);
    final live = site.delay(2);
    final state = await _open(tester, site);
    final pending = state.loadEarlier();
    await tester.pump(_frame);
    expect(site.reads, [3, 2]);
    expect(state.reader.floors.map((r) => r.id), ['203']);
    expect(find.text('虚构讨论标题'), findsNothing);
    live.complete(site.make(2));
    await tester.pumpAndSettle();
    await pending;
    expect(state.reader.floors.map((r) => r.id), ['202', '203']);
  });

  testWidgets('leaving during a previous request saves the visible block', (
    tester,
  ) async {
    final site = _Pages();
    final store = MemoryStore();
    final previous = site.delay(2);
    final state = await _open(tester, site, block: 9, records: store);
    await tester.drag(find.byKey(state.viewport), const Offset(0, 160));
    await tester.pump(_frame);
    expect(site.calls, [3, 2]);
    expect(state.reader.loadingEarlier, isTrue);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await state.saveReadingPosition();
    final saved = jsonDecode(store.values[state.positionKey]!);
    expect(saved['pid'], '203');
    expect(saved['block'], lessThan(9));
    final block = find.byKey(state.keys['203:${saved['block']}']!);
    final top = tester.getTopLeft(find.byKey(state.viewport)).dy;
    expect(tester.getTopLeft(block).dy, closeTo(top - saved['offset'], 1));
    await tester.pumpWidget(const SizedBox.shrink());
    previous.complete(site.make(2));
    await tester.pumpAndSettle();
    expect(jsonDecode(store.values[state.positionKey]!), saved);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pulling at the first floor refreshes exactly once', (
    tester,
  ) async {
    final site = _Pages();
    final state = await _open(tester, site, number: 1);
    state.scroll.jumpTo(state.scroll.position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('虚构讨论标题').hitTestable(), findsOneWidget);
    final request = site.delay(1);
    await tester.drag(find.byKey(state.viewport), const Offset(0, 350));
    for (var i = 0; i < 25; i++) {
      await tester.pump(_frame);
    }
    expect(site.calls, [1, 1]);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    request.complete(site.make(1));
    await tester.pumpAndSettle();
    expect(find.text('虚构讨论标题').hitTestable(), findsOneWidget);
    expect(site.calls, [1, 1]);
    expect(tester.takeException(), isNull);
  });
}
