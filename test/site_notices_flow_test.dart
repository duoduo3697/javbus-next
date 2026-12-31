import 'dart:async';

import 'package:forui/forui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/profile/site_message_pages.dart';
import 'package:jnext/features/profile/site_messages.dart';
import 'package:jnext/features/profile/site_notices.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'remaining_protocol_test.dart' show authenticated;
import 'site_notices_test.dart';
import 'support.dart';

class _MessageReads extends SiteMessagesRepository {
  _MessageReads(super.account);
  final badge = Completer<bool?>();
  final requests = <Uri?>[];
  bool fail = false;
  @override
  Future<bool?> unread() => badge.future;
  @override
  Future<SitePmPage> list({Uri? next}) async {
    requests.add(next);
    if (fail) throw StateError('offline');
    return SitePmPage(const [
      SitePm('1', '456', '示例联系人', '示例消息', '今天'),
    ], next: Uri.parse('https://example.invalid/?page=2'));
  }
}

class _DelayedUnread extends SiteNoticeRepository {
  _DelayedUnread(super.account);
  final first = Completer<bool?>();
  int checks = 0;
  @override
  Future<bool?> unread() async => ++checks == 1 ? first.future : false;
}

void main() {
  testWidgets(
    'inbox displays before badge and retries the failed refresh, not the next page',
    (tester) async {
      final auth = await authenticated(NoticeFixture().adapter);
      addTearDown(auth.dispose);
      final repo = _MessageReads(SiteAccountRepository(auth));
      final c = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          siteMessagesProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(c.dispose);
      final owner = (await c.read(profileProvider.future)).owner;
      c.read(siteUnreadProvider.notifier).update(owner, true);
      final theme = AppTheme.light;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: AppTheme.material(theme),
            builder: (_, child) => FTheme(data: theme, child: child!),
            home: const Scaffold(body: SitePmList()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('示例联系人'), findsOneWidget);
      repo.badge.completeError(StateError('badge failed'));
      await tester.pumpAndSettle();
      expect(find.text('私信读取失败'), findsNothing);
      expect(c.read(siteUnreadProvider)[owner], true);
      repo.fail = true;
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.text('私信读取失败'), findsOneWidget);
      repo.fail = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(repo.requests, [null, null, null]);
    },
  );

  testWidgets(
    'merged reminders render before badge and a badge retry does not read another category or page',
    (tester) async {
      final site = NoticeFixture();
      final auth = await authenticated(site.adapter);
      addTearDown(auth.dispose);
      final owner = auth.user!.owner;
      final repo = _DelayedUnread(SiteAccountRepository(auth));
      final updates = <bool>[];
      final feed = SiteNoticeFeed(repo, owner, onUnread: updates.add);
      addTearDown(feed.dispose);
      var published = false;
      feed.addListener(() {
        if (feed.loaded && !repo.first.isCompleted) published = true;
      });
      SharedPreferences.setMockInitialValues({'mainEntry': '/me'});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(MemoryStore()),
            authRepositoryProvider.overrideWithValue(auth),
            siteNoticeFeedProvider(owner).overrideWithValue(feed),
          ],
          child: const JNextApp(initialLocation: '/me/messages'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.checks, 1);
      expect(published, isTrue);
      expect(updates, isEmpty);
      expect(find.text('虚构系统提醒 80'), findsOneWidget);
      expect(feed.hasMore, isTrue);
      await tester.tap(find.text('未读'));
      await tester.pump();
      final calls = site.adapter.calls.length;
      repo.first.complete(null);
      await tester.pumpAndSettle();
      expect(updates, isEmpty);
      expect(find.text('网站未读状态暂未确认，消息红点保留上次结果'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(updates, [false]);
      expect(repo.checks, 2);
      expect(site.adapter.calls, hasLength(calls));
      expect(feed.items, hasLength(30));
      expect(find.text('虚构系统提醒 80'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
    },
  );

  for (final leave in [true, false]) {
    test(
      'late reminder badge is discarded after ${leave ? "leaving" : "session change"}',
      () async {
        final auth = await authenticated(NoticeFixture().adapter);
        addTearDown(auth.dispose);
        final repo = _DelayedUnread(SiteAccountRepository(auth));
        final updates = <bool>[];
        final feed = SiteNoticeFeed(
          repo,
          auth.user!.owner,
          onUnread: updates.add,
        );
        final published = Completer<void>();
        feed.addListener(() {
          if (feed.loaded && !published.isCompleted) published.complete();
        });
        final loading = feed.load();
        await published.future;
        expect(feed.items, hasLength(30));
        expect(repo.checks, 1);
        if (leave) {
          feed.dispose();
        } else {
          addTearDown(feed.dispose);
          auth.revision++;
        }
        repo.first.complete(false);
        await loading;
        expect(updates, isEmpty);
      },
    );
  }

  testWidgets('failed reminder loading is never presented as an empty inbox', (
    tester,
  ) async {
    final f = NoticeFixture()..failAll = true;
    final auth = await authenticated(f.adapter);
    addTearDown(auth.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 892);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({'mainEntry': '/me'});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          localStoreProvider.overrideWithValue(MemoryStore()),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: const JNextApp(initialLocation: '/me/messages'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('部分提醒读取失败，已保留现有内容，请重试'), findsOneWidget);
    expect(find.text('暂无提醒'), findsNothing);
    await tester.tap(find.text('未读'));
    await tester.pumpAndSettle();
    expect(find.text('本次读取时没有未读提醒'), findsNothing);
    f.failAll = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('虚构系统提醒 80'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    testWidgets(
      'notification snapshot, detail, read-all cancel and rotation at $size',
      (tester) async {
        final f = NoticeFixture();
        final auth = await authenticated(f.adapter);
        addTearDown(auth.dispose);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        SharedPreferences.setMockInitialValues({'mainEntry': '/me'});
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              preferencesProvider.overrideWithValue(prefs),
              localStoreProvider.overrideWithValue(MemoryStore()),
              authRepositoryProvider.overrideWithValue(auth),
            ],
            child: const JNextApp(initialLocation: '/me/messages'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('虚构系统提醒 80'), findsOneWidget);
        final c = ProviderScope.containerOf(
          tester.element(find.byType(SiteMessagesPage)),
        );
        final feed = c.read(siteNoticeFeedProvider(auth.user!.owner));
        expect(feed.items.length, 30);
        expect(c.read(siteUnreadProvider)[auth.user!.owner], false);
        await tester.tap(find.text('未读'));
        await tester.pumpAndSettle();
        expect(find.text('虚构系统提醒 80'), findsOneWidget);
        expect(find.text('虚构系统提醒 70'), findsNothing);
        await tester.tap(find.text('虚构系统提醒 80'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('系统提醒'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        tester.view.physicalSize = Size(size.height, size.width);
        await tester.pumpAndSettle();
        expect(find.text('虚构系统提醒 80'), findsOneWidget);
        expect(find.text('虚构系统提醒 70'), findsNothing);
        await tester.tap(find.byTooltip('消息菜单'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部标为已读'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          f.adapter.calls.any(
            (r) => r.uri.queryParameters.containsKey('ignore'),
          ),
          false,
        );
        await tester.tap(find.byTooltip('消息菜单'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部标为已读'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('标为已读'));
        await tester.pumpAndSettle();
        expect(find.text('暂无未读提醒'), findsOneWidget);
        expect(find.text('网站提醒已全部标为已读'), findsOneWidget);
        expect(feed.items.length, 30);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('加载更多'),
          600,
          scrollable: find.descendant(
            of: find.byKey(const PageStorageKey('site-notices')),
            matching: find.byType(Scrollable),
          ),
          maxScrolls: 30,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('加载更多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
        expect(feed.items.length, 37);
        expect(feed.error, null);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
