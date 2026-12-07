import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/profile/account_avatar_preview.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/profile/profile_widgets.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_account_overview.dart';
import 'package:jnext/features/profile/site_profile_provider.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'fixture_catalog.dart';
import 'forum_write_test.dart' show WriteFixture;
import 'support.dart';

const accountAvatarUrl = 'https://images.example.test/avatar.png';
const accountFields = {
  'UID': '123',
  '性别': '保密',
  '注册时间': '2024-05-18',
  '最后访问': '2026-12-06 09:42',
  '在线时间': '128 小时',
  '个人签名': '这是用于验证长资料自然换行且没有内容丢失的虚构签名。',
  '未知新字段': '仍然完整显示网站返回的资料',
  '积分': '1623',
  '里程': '1280',
  '金钱': '86',
  '用户组': '普通用户',
  '阅读权限': '10',
};

class AccountFixtureProfile extends ProfileController {
  @override
  Future<ProfileState> build() async => const ProfileState('javbus:user:123', {
    'uid': '123',
    'name': '虚构示例用户',
    'sessionValid': false,
  });
  void changeAccount() => state = const AsyncData(
    ProfileState('javbus:user:456', {
      'uid': '456',
      'name': '另一个虚构账号',
      'sessionValid': false,
    }),
  );
}

Future<void> mountAccount(
  WidgetTester tester, {
  Size size = const Size(412, 892),
  double scale = 1,
  String initial = '/me/account',
  String uid = '123',
  Map<String, String> fields = accountFields,
  bool avatar = true,
  ForumMediaLoader? loader,
  AuthRepository? auth,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(MemoryStore()),
        if (auth != null) authRepositoryProvider.overrideWithValue(auth),
        catalogProvider.overrideWithValue(FixtureCatalogRepository()),
        profileProvider.overrideWith(AccountFixtureProfile.new),
        siteProfileProvider(uid).overrideWith(
          (ref) async => SiteProfile(
            uid,
            uid == '123' ? '虚构示例用户' : '虚构他人用户',
            fields,
            avatar: avatar ? accountAvatarUrl : null,
          ),
        ),
        forumMediaLoaderProvider.overrideWithValue(
          loader ??
              (_, _) async => base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
              ),
        ),
      ],
      child: JNextApp(initialLocation: initial),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (size, scale) in [
    (const Size(320, 640), 1.6),
    (const Size(412, 892), 1.0),
    (const Size(1280, 800), 1.0),
    (const Size(800, 1280), 1.3),
  ]) {
    testWidgets('account fields survive layout and rotation at $size/$scale', (
      tester,
    ) async {
      await mountAccount(tester, size: size, scale: scale);
      for (final entry in accountFields.entries.where((e) => e.key != 'UID')) {
        expect(find.text(entry.key), findsOneWidget);
        expect(find.text(entry.value), findsWidgets);
      }
      expect(find.text('UID 123'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-columns')),
        size.width >= 840 * scale ? findsOneWidget : findsNothing,
      );
      await tester.ensureVisible(find.text('查看完整权限'));
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = Size(size.height, size.width);
      await tester.pumpAndSettle();
      expect(find.text(accountFields['个人签名']!), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('both profile entry points open the same account details', (
    tester,
  ) async {
    await mountAccount(tester, initial: '/me');
    await tester.tap(find.byKey(const ValueKey('account-area')));
    await tester.pumpAndSettle();
    expect(find.byType(SiteAccountOverview), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('账号与设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号详情'));
    await tester.pumpAndSettle();
    expect(find.byType(SiteAccountOverview), findsOneWidget);
    expect(find.text('UID 123'), findsOneWidget);
  });
  for (final (size, scale) in [
    (const Size(320, 640), 1.6),
    (const Size(412, 892), 1.0),
    (const Size(1280, 800), 1.0),
    (const Size(800, 1280), 1.3),
  ]) {
    testWidgets('other profile uses shared read-only layout at $size/$scale', (
      tester,
    ) async {
      await mountAccount(
        tester,
        uid: '789',
        fields: {...accountFields, 'UID': '789'},
        initial: '/space/javbus:user:789/details',
        size: size,
        scale: scale,
      );
      expect(find.byType(SiteAccountOverview), findsOneWidget);
      expect(find.text('个人资料'), findsOneWidget);
      expect(find.text('UID 789'), findsOneWidget);
      expect(find.text('私信'), findsOneWidget);
      for (final entry in accountFields.entries.where((e) => e.key != 'UID')) {
        expect(find.text(entry.key), findsWidgets);
        expect(find.text(entry.value), findsWidgets);
      }
      for (final label in [
        '编辑资料',
        '登录奖励',
        '等待首次前台核对',
        '积分与签到',
        '积分记录与规则',
        '查看完整权限',
      ]) {
        expect(find.text(label), findsNothing);
      }
      expect(
        find.byKey(const ValueKey('account-columns')),
        size.width >= 840 * scale ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = Size(size.height, size.width);
      await tester.pumpAndSettle();
      expect(find.text(accountFields['个人签名']!), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('own space details retain own account actions', (tester) async {
    await mountAccount(tester, initial: '/space/javbus:user:123/details');
    expect(find.byType(SiteAccountOverview), findsOneWidget);
    expect(find.text('账号详情'), findsOneWidget);
    expect(find.text('编辑资料'), findsOneWidget);
    expect(find.text('登录奖励'), findsOneWidget);
    expect(find.text('私信'), findsNothing);
  });
  testWidgets(
    'space identity opens shared details and returns without writes',
    (tester) async {
      final f = WriteFixture();
      addTearDown(f.close);
      await mountAccount(
        tester,
        uid: '789',
        initial: '/space/javbus:user:789',
        auth: f.auth,
      );
      await tester.tap(find.byKey(const ValueKey('space-profile')));
      await tester.pumpAndSettle();
      expect(find.byType(SiteAccountOverview), findsOneWidget);
      expect(find.text('UID 789'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('space-profile')), findsOneWidget);
      expect(f.posts, 0);
    },
  );
  testWidgets(
    'other profile omits missing groups rather than current account data',
    (tester) async {
      await mountAccount(
        tester,
        uid: '789',
        initial: '/space/javbus:user:789/details',
        size: const Size(1280, 800),
        fields: const {'UID': '789', '个人签名': '只有公开签名'},
        avatar: false,
      );
      expect(find.text('只有公开签名'), findsOneWidget);
      expect(find.text('积分'), findsNothing);
      expect(find.text('等级与权限'), findsNothing);
      expect(find.byKey(const ValueKey('account-columns')), findsNothing);
      expect(find.bySemanticsLabel('预览头像'), findsNothing);
    },
  );
  testWidgets(
    'other avatar uses viewer session and target referer, then rejects account change',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final referers = <Uri>[];
      await mountAccount(
        tester,
        uid: '789',
        initial: '/space/javbus:user:789/details',
        loader: (_, referer) async {
          referers.add(referer);
          return base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
          );
        },
      );
      await tester.tap(find.bySemanticsLabel('预览头像'));
      await tester.pumpAndSettle();
      final preview = tester.widget<AccountAvatarPreview>(
        find.byType(AccountAvatarPreview),
      );
      expect(preview.owner, 'javbus:user:123');
      expect(referers.single.queryParameters['uid'], '789');
      await tester.tap(find.byTooltip('放大头像'));
      await tester.pumpAndSettle();
      expect(find.text('150%'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AccountAvatarPreview)),
      );
      (container.read(profileProvider.notifier) as AccountFixtureProfile)
          .changeAccount();
      await tester.pumpAndSettle();
      expect(find.text('账号状态已变化，请返回重试'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsNothing);
      semantics.dispose();
    },
  );
  testWidgets(
    'missing avatar retains a circular placeholder without empty preview action',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await mountAccount(tester, avatar: false);
      expect(find.bySemanticsLabel('预览头像'), findsNothing);
      final box = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(PersonAvatar).first,
              matching: find.byType(Container),
            )
            .first,
      );
      expect((box.decoration as BoxDecoration).shape, BoxShape.circle);
      expect(find.byType(AccountAvatarPreview), findsNothing);
      semantics.dispose();
    },
  );
  testWidgets(
    'avatar preview reuses image bytes, zooms and returns to scroll position',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var reads = 0;
      await mountAccount(
        tester,
        loader: (_, _) async {
          reads++;
          return base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
          );
        },
      );
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const PageStorageKey('account-details-123')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      scroll.position.jumpTo(24);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('预览头像'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountAvatarPreview), findsOneWidget);
      expect(reads, 1);
      await tester.tap(find.byTooltip('放大头像'));
      await tester.pumpAndSettle();
      expect(find.text('150%'), findsOneWidget);
      await tester.tap(find.text('适合屏幕'));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, 24);
      expect(find.byType(SiteAccountOverview), findsOneWidget);
      semantics.dispose();
    },
  );
  testWidgets(
    'preview failure retries and account change removes the old image',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var reads = 0;
      await mountAccount(
        tester,
        loader: (_, _) async {
          reads++;
          throw StateError('fixture-unavailable');
        },
      );
      await tester.tap(find.bySemanticsLabel('预览头像'));
      await tester.pumpAndSettle();
      expect(find.text('头像加载失败'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AccountAvatarPreview)),
      );
      (container.read(profileProvider.notifier) as AccountFixtureProfile)
          .changeAccount();
      await tester.pumpAndSettle();
      expect(find.text('账号状态已变化，请返回重试'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsNothing);
      semantics.dispose();
    },
  );
}
