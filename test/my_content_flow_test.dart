import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/profile/my_content_repository.dart';
import 'package:jnext/features/profile/javbus_my_content_repository.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';
import 'my_content_test.dart';

Future<void> mount(
  WidgetTester tester,
  MyContentFixture f,
  MemoryStore store,
  Size size, {
  MyContentRepository? repository,
  String route = '/me/content',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues({'mainEntry': '/me'});
  final prefs = await SharedPreferences.getInstance();
  final forum = JavbusForumRepository(f.transport);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        authRepositoryProvider.overrideWithValue(f.auth),
        myContentRepositoryProvider.overrideWithValue(
          repository ?? JavbusMyContentRepository(f.auth),
        ),
        forumReadRepositoryProvider.overrideWithValue(forum),
        catalogProvider.overrideWithValue(
          JavbusCatalogRepository(store, client: f.transport, forum: forum),
        ),
      ],
      child: JNextApp(initialLocation: route),
    ),
  );
  await tester.pumpAndSettle();
}

class DelayedContent implements MyContentRepository {
  final pending = Completer<MyContentPageData>();
  int requests = 0;
  @override
  Future<MyContentPageData> fetch(MyContentKind kind, {Uri? next}) async {
    if (++requests == 1) return const MyContentPageData([]);
    return pending.future;
  }
}

void main() {
  testWidgets(
    'pulling an empty personal list displays only the refresh progress',
    (tester) async {
      final f = MyContentFixture();
      await f.initialize();
      addTearDown(f.close);
      final repository = DelayedContent();
      await mount(
        tester,
        f,
        MemoryStore(),
        const Size(390, 844),
        repository: repository,
      );
      expect(find.text('还没有主题'), findsOneWidget);
      await tester.drag(find.byType(ListView).last, const Offset(0, 520));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(repository.requests, 2);
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      repository.pending.complete(const MyContentPageData([]));
      await tester.pumpAndSettle();
      expect(find.text('还没有主题'), findsOneWidget);
    },
  );

  testWidgets(
    'empty personal content is visible above navigation on a short screen',
    (tester) async {
      final f = MyContentFixture()..emptyLists = true;
      await f.initialize();
      addTearDown(f.close);
      await mount(tester, f, MemoryStore(), const Size(892, 412), route: '/me');
      final message = tester.getRect(find.text('还没有主题'));
      final viewport = tester.getRect(find.byType(NestedScrollView));
      expect(message.top, greaterThan(viewport.top));
      expect(message.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    testWidgets(
      'My films opens its filter only on repeat and remembers its choice across tabs at $size',
      (tester) async {
        final f = MyContentFixture()..emptyLists = true;
        await f.initialize();
        addTearDown(f.close);
        await mount(tester, f, MemoryStore(), size, route: '/me');
        final films = find.widgetWithText(Tab, '本地');
        await tester.tap(films);
        await tester.pumpAndSettle();
        expect(find.text('已匹配影片 · 0 部影片'), findsOneWidget);
        expect(find.text('未匹配影片'), findsNothing);
        await tester.tap(films);
        await tester.pumpAndSettle();
        await tester.tap(find.text('未匹配影片'));
        await tester.pumpAndSettle();
        expect(find.text('未匹配影片 · 0 个文件'), findsOneWidget);
        await tester.tap(find.widgetWithText(Tab, '回复'));
        await tester.pumpAndSettle();
        await tester.tap(films);
        await tester.pumpAndSettle();
        expect(find.text('未匹配影片 · 0 个文件'), findsOneWidget);
        await tester.tap(find.text('目录管理'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('添加目录'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'four roots load own content on demand and retain each category at $size',
      (tester) async {
        final f = MyContentFixture();
        await f.initialize();
        addTearDown(f.close);
        await mount(tester, f, MemoryStore(), size, route: '/favorites');
        expect(f.listReads, 0);
        expect(find.byKey(const ValueKey('profile-drafts')), findsNothing);
        await tester.tap(find.widgetWithText(Tab, '演员'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('我的').last);
        await tester.pumpAndSettle();
        expect(find.text('虚构原帖 101'), findsOneWidget);
        await tester.tap(find.widgetWithText(Tab, '回复'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
        expect(find.text('虚构回复摘要'), findsNWidgets(2));
        final reads = f.listReads;
        await tester.tap(find.text('收藏'));
        await tester.pumpAndSettle();
        expect(
          tester
                  .widget<TabBar>(
                    find.byKey(const ValueKey('favorite-categories')),
                  )
                  .controller
                  ?.index ??
              DefaultTabController.of(
                tester.element(
                  find.byKey(const ValueKey('favorite-categories')),
                ),
              ).index,
          1,
        );
        await tester.tap(find.text('我的').last);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TabBar>(find.byKey(const ValueKey('content-categories')))
              .controller!
              .index,
          1,
        );
        expect(find.text('虚构回复摘要'), findsNWidgets(2));
        expect(f.listReads, reads);
        expect(find.byKey(const ValueKey('profile-drafts')), findsNothing);
        GoRouter.of(tester.element(find.byType(TabBar).last))
            .push('/me/drafts');
        await tester.pumpAndSettle();
        expect(find.text('本地'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('虚构回复摘要'), findsNWidgets(2));
        expect(f.adapter.calls.where((r) => r.method == 'POST'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'real own tabs paginate, retain records on failure and open exact reply at $size',
      (tester) async {
        final f = MyContentFixture();
        await f.initialize();
        addTearDown(f.close);
        final store = MemoryStore();
        await mount(tester, f, store, size);
        expect(find.text('虚构原帖 101'), findsOneWidget);
        expect(
          find
              .ancestor(
                of: find.text('虚构原帖 101'),
                matching: find.byType(InkWell),
              )
              .first,
          findsOneWidget,
        );
        expect(find.text('网站建议'), findsOneWidget);
        expect(find.text('2026-01-01 10:00'), findsOneWidget);
        expect(
          tester
              .getSize(
                find
                    .ancestor(
                      of: find.text('虚构原帖 101'),
                      matching: find.byType(InkWell),
                    )
                    .first,
              )
              .width,
          lessThanOrEqualTo(760),
        );
        await tester.tap(find.text('回复'));
        await tester.pumpAndSettle();
        expect(find.text('虚构回复摘要'), findsOneWidget);
        f.failSecond = true;
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
        expect(find.text('虚构回复摘要'), findsOneWidget);
        expect(find.text('后续内容加载失败，再次上滑重试'), findsOneWidget);
        expect(find.text('重试'), findsNothing);
        f.failSecond = false;
        await tester.drag(find.byType(ListView).last, const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(find.text('虚构回复摘要'), findsNWidgets(2));
        await tester.tap(find.text('虚构回复摘要').last);
        await tester.pumpAndSettle();
        expect(find.byType(RemotePostReader), findsOneWidget);
        expect(
          find.textContaining('虚构后页回复', findRichText: true),
          findsAtLeastNWidgets(1),
        );
        expect(
          tester
              .widget<RemotePostReader>(find.byType(RemotePostReader))
              .initialReplyId,
          '202',
        );
        expect(
          f.adapter.calls.any(
            (r) =>
                r.uri.queryParameters['goto'] == 'findpost' &&
                r.uri.queryParameters['pid'] == '202',
          ),
          true,
        );
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('虚构回复摘要'), findsNWidgets(2));
        await tester.tap(find.text('点评'));
        await tester.pumpAndSettle();
        expect(find.text('虚构点评摘要'), findsOneWidget);
        expect(f.adapter.calls.where((r) => r.method == 'POST'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'real site drafts stay separate from local drafts and never open a mock publishing form',
    (tester) async {
      final f = MyContentFixture();
      await f.initialize();
      addTearDown(f.close);
      final store = MemoryStore();
      const key = 'javbus:user:42:javbus:post:101:reply::';
      await store.writeDraft(
        key,
        jsonEncode(
          const ForumDraft(
            body: '虚构本地回复草稿',
            postId: 'javbus:post:101',
            operation: 'reply',
          ).toJson(),
        ),
      );
      await mount(tester, f, store, const Size(412, 892), route: '/me/drafts');
      expect(find.text('虚构本地回复草稿'), findsOneWidget);
      await tester.tap(find.text('站内'));
      await tester.pumpAndSettle();
      expect(find.text('虚构原帖 101'), findsOneWidget);
      expect(find.textContaining('站内草稿样本'), findsNothing);
      await tester.tap(find.text('虚构原帖 101'));
      await tester.pumpAndSettle();
      expect(find.text('编辑站内草稿'), findsOneWidget);
      expect(find.text('保存演示草稿'), findsNothing);
      expect(find.text('发布到网站'), findsNothing);
      expect(
        f.adapter.calls.any((r) => r.uri.queryParameters['action'] == 'edit'),
        true,
      );
      expect(store.drafts.keys, {key});
      expect(f.adapter.calls.where((r) => r.method == 'POST'), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
