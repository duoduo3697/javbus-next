import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/app_menu.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/login_page.dart';

import 'auth_test.dart' show FakeSite, MemorySession;

class CaptchaSite extends FakeSite {
  bool failImage = false, failForm = false, invalidImage = false;
  @override
  ResponseBody respond(RequestOptions request) {
    if (request.uri.path == '/forum/member.php' &&
        request.method == 'GET' &&
        failForm) {
      return ResponseBody.fromString('unavailable', 503);
    }
    if (request.uri.path == '/forum/misc.php' &&
        request.uri.queryParameters['action'] != 'update') {
      if (failImage) return ResponseBody.fromString('unavailable', 503);
      if (invalidImage) {
        return ResponseBody.fromBytes(
          Uint8List.fromList([1, 2, 3]),
          200,
          headers: {
            Headers.contentTypeHeader: ['image/png'],
          },
        );
      }
    }
    return super.respond(request);
  }
}

class PendingLoginAuth extends AuthRepository {
  PendingLoginAuth(CaptchaSite site)
    : super(
        store: MemorySession(),
        client: site.transport(),
        loginClient: site.transport,
      );
  final ready = Completer<void>();
  @override
  Future<LoginChallenge> beginLogin() async {
    await ready.future;
    return super.beginLogin();
  }
}

Future<AuthRepository> launch(
  WidgetTester tester,
  CaptchaSite site, {
  Size size = const Size(390, 844),
  bool dark = false,
  double scale = 1,
  double keyboard = 0,
  AuthRepository? repository,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final auth =
      repository ??
      AuthRepository(
        store: MemorySession(),
        client: site.transport(),
        loginClient: site.transport,
      );
  addTearDown(auth.dispose);
  final theme = dark ? AppTheme.dark : AppTheme.light;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authRepositoryProvider.overrideWithValue(auth)],
      child: MaterialApp(
        theme: AppTheme.material(theme),
        home: FTheme(data: theme, child: const SiteLoginPage()),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return auth;
}

Finder input(String name) => find.byKey(ValueKey('login-$name'));
String value(WidgetTester tester, String name) =>
    tester.widget<TextFormField>(input(name)).controller!.text;

void main() {
  testWidgets(
    'initial load shows the stable form with a captcha-only spinner',
    (tester) async {
      final site = CaptchaSite();
      final auth = PendingLoginAuth(site);
      await launch(tester, site, repository: auth, settle: false);
      expect(input('captcha'), findsOneWidget);
      expect(find.text('安全提问（可选）'), findsOneWidget);
      expect(find.byType(AppSelectField<String>), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.descendant(
          of: input('captcha'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      final captchaTop = tester.getTopLeft(input('captcha')).dy;
      await tester.enterText(input('username'), 'fixture');
      auth.ready.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.getTopLeft(input('captcha')).dy, captchaTop);
      expect(value(tester, 'username'), 'fixture');
      expect(find.bySemanticsLabel('登录验证码'), findsOneWidget);
    },
  );
  for (final size in [
    const Size(320, 640),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'login compound field fits $size dark=$dark with large text and keyboard',
        (tester) async {
          await launch(
            tester,
            CaptchaSite(),
            size: size,
            dark: dark,
            scale: 1.6,
            keyboard: size.height < 500 ? 150 : 0,
          );
          expect(find.text('使用 JavBus 网站账号登录'), findsNothing);
          expect(find.text('刷新登录表单'), findsNothing);
          expect(find.byType(AppSelectField<String>), findsNothing);
          expect(find.byType(TextFormField), findsNWidgets(3));
          expect(find.bySemanticsLabel('JNext'), findsOneWidget);
          await tester.ensureVisible(input('captcha'));
          final text = find.descendant(
            of: input('captcha'),
            matching: find.byType(EditableText),
          );
          final image = find.bySemanticsLabel('登录验证码');
          final refresh = find.byKey(const ValueKey('login-captcha-refresh'));
          expect(
            tester.getRect(text).right,
            lessThanOrEqualTo(tester.getRect(image).left),
          );
          expect(find.byTooltip('刷新验证码'), findsNothing);
          expect(
            tester.getRect(refresh).contains(tester.getCenter(image)),
            isTrue,
          );
          expect(tester.getSize(refresh).width, greaterThanOrEqualTo(48));
          await tester.ensureVisible(find.text('安全提问（可选）'));
          await tester.tap(find.text('安全提问（可选）'));
          await tester.pumpAndSettle();
          expect(find.byType(AppSelectField<String>), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'captcha failure retries only the image, keeps credentials and prevents stale submission',
    (tester) async {
      final site = CaptchaSite()..failImage = true;
      await launch(tester, site);
      expect(find.textContaining('验证码加载失败'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(input('username'), 'fixture-user');
      await tester.enterText(input('password'), 'fixture-password');
      site.failImage = false;
      await tester.tap(find.byKey(const ValueKey('login-captcha-refresh')));
      await tester.pumpAndSettle();
      expect(find.textContaining('验证码加载失败'), findsNothing);
      expect(value(tester, 'username'), 'fixture-user');
      expect(value(tester, 'password'), 'fixture-password');
      expect(
        site.calls.where((r) => r.uri.path == '/forum/member.php'),
        hasLength(1),
      );
      final scripts = site.calls
          .where((r) => r.uri.queryParameters['action'] == 'update')
          .toList();
      expect(scripts, hasLength(2));
      expect(
        scripts[0].uri.queryParameters['_'],
        isNot(scripts[1].uri.queryParameters['_']),
      );
      await tester.enterText(input('captcha'), 'OLD');
      await tester.tap(find.bySemanticsLabel('更换验证码图片'));
      await tester.pumpAndSettle();
      expect(value(tester, 'captcha'), isEmpty);
      expect(value(tester, 'password'), 'fixture-password');
      expect(site.calls.where((r) => r.method == 'POST'), isEmpty);
    },
  );

  testWidgets(
    'security disclosure and failed submit retain selected question, answer and password',
    (tester) async {
      final site = CaptchaSite()..rejectLogin = true;
      await launch(tester, site);
      await tester.enterText(input('username'), 'fixture');
      await tester.enterText(input('password'), 'fixture-password');
      await tester.tap(find.byTooltip('显示密码'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: input('password'),
                matching: find.byType(EditableText),
              ),
            )
            .obscureText,
        isFalse,
      );
      await tester.tap(find.text('安全提问（可选）'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AppSelectField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('母亲的名字').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(input('answer'));
      await tester.enterText(input('answer'), 'fixture-answer');
      await tester.tap(find.text('安全提问（已选择）'));
      await tester.pumpAndSettle();
      expect(input('answer'), findsNothing);
      await tester.enterText(input('captcha'), 'DEMO');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(value(tester, 'password'), 'fixture-password');
      expect(value(tester, 'captcha'), isEmpty);
      final post = site.calls.singleWhere((r) => r.method == 'POST');
      expect(post.data['questionid'], '1');
      expect(post.data['answer'], 'fixture-answer');
      await tester.tap(find.text('安全提问（已选择）'));
      await tester.pumpAndSettle();
      expect(value(tester, 'answer'), 'fixture-answer');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'initial form failure uses captcha recovery without exposing source errors',
    (tester) async {
      final site = CaptchaSite()..failForm = true;
      await launch(tester, site);
      expect(find.textContaining('验证码加载失败'), findsOneWidget);
      expect(find.textContaining('网站'), findsNothing);
      expect(find.byTooltip('重新加载'), findsNothing);
      expect(find.text('安全提问（可选）'), findsOneWidget);
      expect(input('captcha'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(input('username'), 'fixture');
      site.failForm = false;
      await tester.tap(find.byKey(const ValueKey('login-captcha-refresh')));
      await tester.pumpAndSettle();
      expect(find.textContaining('验证码加载失败'), findsNothing);
      expect(value(tester, 'username'), 'fixture');
      expect(input('captcha'), findsOneWidget);
    },
  );

  testWidgets(
    'an invalid image has a local recovery state and cannot be submitted',
    (tester) async {
      await launch(tester, CaptchaSite()..invalidImage = true);
      await tester.pumpAndSettle();
      expect(find.textContaining('验证码加载失败'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
