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

void main() {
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
