import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/session_gate.dart';
import 'package:jnext/app/startup_profile_gate.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_profile_provider.dart';

import 'auth_test.dart' show MemorySession;
import 'session_gate_test.dart' show GateAuth;

const fixtureProfile = SiteProfile('42', '虚构账号', {
  '里程': '128',
}, avatar: 'https://images.example.test/avatar.png');

void main() {
  testWidgets(
    'verified startup begins the shared profile on the first gate build',
    (tester) async {
      final auth = GateAuth(MemorySession())..signIn('42');
      addTearDown(auth.dispose);
      final profile = Completer<SiteProfile>();
      var reads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            siteProfileProvider('42').overrideWith((ref) {
              reads++;
              return profile.future;
            }),
          ],
          child: const StartupProfileGate(
            waiting: SizedBox(),
            child: MaterialApp(home: Text('site')),
          ),
        ),
      );
      expect(reads, 1);
      expect(auth.verifies, 0);
      expect(find.text('site'), findsNothing);
      profile.complete(fixtureProfile);
      await tester.pumpAndSettle();
      expect(find.text('site'), findsOneWidget);
      expect(reads, 1);
    },
  );

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets(
      'restored login waits for shared profile, retains it for later My and details, never reopens loading on refresh at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final auth = GateAuth(MemorySession())
          ..user = const SiteUser(uid: '42', name: '虚构账号');
        addTearDown(auth.dispose);
        final initial = Completer<SiteProfile>(),
            refresh = Completer<SiteProfile>();
        var reads = 0;
        final c = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            siteProfileProvider('42').overrideWith((ref) {
              reads++;
              return reads == 1 ? initial.future : refresh.future;
            }),
          ],
        );
        addTearDown(c.dispose);
        await tester.pumpWidget(
          SessionGate(
            auth: auth,
            guest: () => const MaterialApp(home: Text('guest')),
            waiting: () => const MaterialApp(home: Text('checking')),
            site: () => UncontrolledProviderScope(
              container: c,
              child: const StartupProfileGate(
                waiting: MaterialApp(home: Text('checking')),
                child: MaterialApp(home: Text('main')),
              ),
            ),
          ),
        );
        expect(reads, 0);
        expect(find.text('checking'), findsOneWidget);
        auth.verification.complete();
        await tester.pumpAndSettle();
        expect(auth.verified, isTrue);
        expect(reads, 1);
        expect(find.text('checking'), findsOneWidget);
        expect(find.text('main'), findsNothing);
        initial.complete(fixtureProfile);
        await tester.pumpAndSettle();
        expect(find.text('main'), findsOneWidget);
        // No profile consumer in the main page yet: the startup value must survive.
        await tester.pump(const Duration(seconds: 2));
        expect(
          await c.read(siteProfileProvider('42').future),
          same(fixtureProfile),
        );
        expect(
          await c.read(siteProfileProvider('42').future),
          same(fixtureProfile),
        );
        expect(reads, 1);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(reads, 1);
        expect(find.text('main'), findsOneWidget);
        c.invalidate(siteProfileProvider('42'));
        await tester.pump();
        expect(reads, 2);
        expect(find.text('checking'), findsNothing);
        refresh.complete(const SiteProfile('42', '虚构账号', {'里程': '129'}));
        await tester.pumpAndSettle();
        expect(
          c.read(siteProfileProvider('42')).requireValue.fields['里程'],
          '129',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'expiration during startup drops late private profile and does not enter the site',
    (tester) async {
      final auth = GateAuth(MemorySession())
        ..user = const SiteUser(uid: '42', name: '虚构账号');
      addTearDown(auth.dispose);
      final data = Completer<SiteProfile>();
      var disposed = false;
      await tester.pumpWidget(
        SessionGate(
          auth: auth,
          guest: () => const MaterialApp(home: Text('guest')),
          waiting: () => const MaterialApp(home: Text('checking')),
          site: () => ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(auth),
              siteProfileProvider('42').overrideWith((ref) {
                ref.onDispose(() => disposed = true);
                return data.future;
              }),
            ],
            child: const StartupProfileGate(
              waiting: MaterialApp(home: Text('checking')),
              child: MaterialApp(home: Text('main')),
            ),
          ),
        ),
      );
      auth.verification.complete();
      await tester.pumpAndSettle();
      await auth.expire();
      await tester.pumpAndSettle();
      expect(find.text('guest'), findsOneWidget);
      expect(disposed, isTrue);
      data.complete(fixtureProfile);
      await tester.pumpAndSettle();
      expect(find.text('main'), findsNothing);
      expect(find.text('guest'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'profile read failure does not invalidate verified login or trap startup',
    (tester) async {
      final auth = GateAuth(MemorySession())
        ..user = const SiteUser(uid: '42', name: '虚构账号');
      addTearDown(auth.dispose);
      final data = Completer<SiteProfile>();
      final c = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          siteProfileProvider('42').overrideWith((ref) => data.future),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        SessionGate(
          auth: auth,
          guest: () => const MaterialApp(home: Text('guest')),
          waiting: () => const MaterialApp(home: Text('checking')),
          site: () => UncontrolledProviderScope(
            container: c,
            child: const StartupProfileGate(
              waiting: MaterialApp(home: Text('checking')),
              child: MaterialApp(home: Text('main')),
            ),
          ),
        ),
      );
      auth.verification.complete();
      await tester.pumpAndSettle();
      data.completeError(Exception('profile unavailable'));
      await tester.pumpAndSettle();
      expect(auth.verified, isTrue);
      expect(find.text('main'), findsOneWidget);
      expect(find.text('guest'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
