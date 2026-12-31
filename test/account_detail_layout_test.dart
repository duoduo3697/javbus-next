import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/profile/account_avatar_preview.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/profile/settings_components.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/auth/captcha_field.dart';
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
  SiteAccountRepository? account,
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
        if (account != null) siteAccountProvider.overrideWithValue(account),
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
              (_, _, _) async => base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
              ),
        ),
      ],
      child: JNextApp(initialLocation: initial),
    ),
  );
  await tester.pumpAndSettle();
}

class SecurityFixture extends SiteAccountRepository {
  SecurityFixture() : super(WriteFixture().auth);
  int images = 0;
  bool failImage = false;
  @override
  Future<SiteForm> form(String kind, {String? group}) async => SiteForm(
    owner: 'javbus:user:123',
    revision: 1,
    kind: kind,
    page: Uri.parse('https://example.test/profile'),
    action: Uri.parse('https://example.test/save'),
    fields: [
      for (final entry in {
        'oldpassword': '旧密码',
        'newpassword': '新密码',
        'newpassword2': '确认新密码',
        'emailnew': '邮箱',
        'questionidnew': '安全提问',
        'answernew': '安全提问答案',
      }.entries)
        SiteField(
          name: entry.key,
          label: entry.value,
          type: entry.key == 'questionidnew'
              ? 'select'
              : entry.key == 'emailnew'
              ? 'text'
              : 'password',
          value: entry.key == 'emailnew' ? 'fiction@example.test' : '',
          options: entry.key == 'questionidnew' ? {'': '不变', '1': '虚构提问'} : {},
        ),
    ],
    hidden: {},
    captchaScript: Uri.parse('https://example.test/code'),
  );
  @override
  Future<Uint8List?> captcha(SiteForm form) async {
    images++;
    if (failImage) throw StateError('offline');
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
    );
  }
}

void main() {
  testWidgets(
    'security opens a menu, isolates tasks and refreshes only the captcha',
    (tester) async {
      final repo = SecurityFixture();
      await mountAccount(tester, account: repo, initial: '/me/security');
      expect(find.text('旧密码'), findsNothing);
      expect(find.text('f•••@example.test'), findsOneWidget);
      expect(repo.images, 0);
      for (final task in ['修改密码', '安全提问', '修改邮箱']) {
        await tester.tap(find.text(task));
        await tester.pumpAndSettle();
        expect(find.text('旧密码'), findsOneWidget);
        expect(
          find.text('新密码'),
          task == '修改密码' ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('安全提问答案'),
          task == '安全提问' ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('新邮箱'),
          task == '修改邮箱' ? findsOneWidget : findsNothing,
        );
        expect(find.byType(CaptchaField), findsOneWidget);
        final input = find.byKey(const ValueKey('login-captcha'));
        await tester.enterText(
          find.byType(TextFormField).first,
          'example-input',
        );
        await tester.enterText(input, '1111');
        repo.failImage = true;
        await tester.tap(find.bySemanticsLabel('更换验证码图片'));
        await tester.pumpAndSettle();
        expect(find.text('验证码加载失败，点击图片重试'), findsOneWidget);
        expect(find.text('1111'), findsNothing);
        expect(
          tester
              .widget<TextFormField>(find.byType(TextFormField).first)
              .controller!
              .text,
          'example-input',
        );
        repo.failImage = false;
        await tester.tap(find.bySemanticsLabel('重试加载验证码'));
        await tester.pumpAndSettle();
        expect(find.textContaining('验证码加载失败'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(repo.images, 9);
    },
  );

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
      for (final entry in accountFields.entries.where(
        (e) => e.key != 'UID' && e.key != '用户组',
      )) {
        expect(find.text(entry.key), findsOneWidget);
        expect(find.text(entry.value), findsWidgets);
      }
      expect(find.text('UID 123'), findsOneWidget);
      expect(find.byKey(const ValueKey('account-columns')), findsNothing);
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
    await tester.tap(find.text('个人信息'));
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
      for (final entry in accountFields.entries.where(
        (e) => e.key != 'UID' && e.key != '用户组',
      )) {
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
      expect(find.byKey(const ValueKey('account-columns')), findsNothing);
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
    expect(find.text('个人信息'), findsOneWidget);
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
        loader: (_, referer, _) async {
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
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(SettingsAvatar).first,
              matching: find.byType(DecoratedBox),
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
        loader: (_, _, _) async {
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
      await tester.drag(find.byType(InteractiveViewer), const Offset(0, 160));
      await tester.pumpAndSettle();
      expect(find.byType(AccountAvatarPreview), findsOneWidget);
      await tester.tap(find.text('适合屏幕'));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      await tester.drag(find.byType(InteractiveViewer), const Offset(0, 160));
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
        loader: (_, _, _) async {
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
