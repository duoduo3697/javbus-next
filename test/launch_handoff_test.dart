import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/launch_ready.dart';
import 'package:jnext/app/session_gate.dart';
import 'package:jnext/app/startup_profile_gate.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_profile_provider.dart';
import 'package:jnext/shared/widgets/launch_mark.dart';

import 'auth_test.dart' show MemorySession;
import 'session_gate_test.dart' show GateAuth;

Widget waiting(bool dark) =>
    LaunchMark(mode: dark ? ThemeMode.dark : ThemeMode.light);

void main() {
  const channel = MethodChannel('io.github.jnext/actions');

  testWidgets('standalone launch follows platform brightness and safe area', (
    tester,
  ) async {
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    final scale = tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(top: 40 * scale, bottom: 20 * scale);
    addTearDown(tester.view.resetPadding);
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(const LaunchMark(mode: ThemeMode.system));
    expect(find.byType(Navigator), findsNothing);
    expect(find.bySemanticsLabel('正在启动'), findsOneWidget);
    final mark = find.byType(CustomPaint);
    expect(tester.getSize(mark), const Size.square(288));
    expect(tester.getCenter(mark), const Offset(400, 310));
    expect(
      tester.widget<ColoredBox>(find.byType(ColoredBox)).color,
      AppTheme.light.colors.background,
    );
    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    expect(
      tester.widget<ColoredBox>(find.byType(ColoredBox)).color,
      AppTheme.dark.colors.background,
    );
  });

  for (final dark in [false, true]) {
    testWidgets(
      'launch cover is released once after the destination frame, not during login/profile waiting; dark=$dark',
      (tester) async {
        var signals = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'launchReady') {
                signals++;
                expect(find.text('account'), findsOneWidget);
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final auth = GateAuth(MemorySession())
          ..user = const SiteUser(uid: '42', name: '虚构用户');
        addTearDown(auth.dispose);
        final profile = Completer<SiteProfile>();
        await tester.pumpWidget(
          SessionGate(
            auth: auth,
            waiting: () => waiting(dark),
            guest: () =>
                const LaunchReady(child: MaterialApp(home: Text('guest'))),
            site: () => ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(auth),
                siteProfileProvider('42').overrideWith((ref) => profile.future),
              ],
              child: StartupProfileGate(
                waiting: waiting(dark),
                child: const LaunchReady(
                  child: MaterialApp(home: Text('account')),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(signals, 0);
        expect(auth.verifies, 1);
        expect(find.byType(MaterialApp), findsNothing);
        expect(find.byType(LaunchMark), findsOneWidget);
        expect(
          tester.widget<ColoredBox>(find.byType(ColoredBox)).color,
          (dark ? AppTheme.dark : AppTheme.light).colors.background,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        auth.verification.complete();
        await tester.pumpAndSettle();
        expect(signals, 0);
        expect(find.byType(LaunchMark), findsOneWidget);
        expect(find.byType(MaterialApp), findsNothing);
        profile.complete(const SiteProfile('42', '虚构用户', {'里程': '12'}));
        await tester.pumpAndSettle();
        expect(signals, 1);
        expect(find.byType(LaunchMark), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(signals, 1);
        expect(auth.verifies, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final failProfile in [false, true]) {
    testWidgets(
      'login timeout or profile failure releases cover to the correct mode; profile=$failProfile',
      (tester) async {
        var signals = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'launchReady') signals++;
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final auth = GateAuth(MemorySession())
          ..user = const SiteUser(uid: '42', name: '虚构用户');
        addTearDown(auth.dispose);
        await tester.pumpWidget(
          SessionGate(
            auth: auth,
            waiting: () => waiting(false),
            guest: () =>
                const LaunchReady(child: MaterialApp(home: Text('guest'))),
            site: () => ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(auth),
                siteProfileProvider('42').overrideWith(
                  (ref) =>
                      Future<SiteProfile>.error(Exception('profile failed')),
                ),
              ],
              child: StartupProfileGate(
                waiting: waiting(false),
                child: const LaunchReady(
                  child: MaterialApp(home: Text('account')),
                ),
              ),
            ),
          ),
        );
        if (failProfile) {
          auth.verification.complete();
        } else {
          auth.verification.completeError(TimeoutException('login timed out'));
        }
        await tester.pumpAndSettle();
        expect(signals, 1);
        expect(find.text(failProfile ? 'account' : 'guest'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
