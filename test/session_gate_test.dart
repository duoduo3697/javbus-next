import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/session_gate.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';

import 'auth_test.dart' show MemorySession;

class GateAuth extends AuthRepository {
  GateAuth(MemorySession store) : super(store: store);
  final verification = Completer<void>();
  int verifies = 0;
  @override
  Future<void> verify() async {
    verifies++;
    await verification.future;
    verified = true;
    notifyListeners();
  }

  void signIn(String uid) {
    user = SiteUser(uid: uid, name: 'Fixture user');
    verified = true;
    revision++;
    notifyListeners();
  }
}

class DisposableSite extends StatefulWidget {
  const DisposableSite(this.onDispose, {super.key});
  final VoidCallback onDispose;
  @override
  State<DisposableSite> createState() => _DisposableSiteState();
}

class _DisposableSiteState extends State<DisposableSite> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const MaterialApp(home: Text('private site content'));
}

void main() {
  testWidgets(
    'guest never constructs the site; expiration disposes the private tree even if secure clearing fails',
    (tester) async {
      final store = MemorySession();
      final failingAuth = GateAuth(store);
      var constructed = 0, disposed = 0;
      await tester.pumpWidget(
        SessionGate(
          auth: failingAuth,
          waiting: () => const MaterialApp(home: Text('checking')),
          guest: () => const MaterialApp(home: Text('guest catalog')),
          site: () {
            constructed++;
            return DisposableSite(() => disposed++);
          },
        ),
      );
      expect(constructed, 0);
      expect(find.text('guest catalog'), findsOneWidget);
      expect(failingAuth.verifies, 0);
      failingAuth.signIn('42');
      await tester.pumpAndSettle();
      expect(constructed, 1);
      expect(find.text('private site content'), findsOneWidget);
      store.fail = true;
      await expectLater(failingAuth.expire(), throwsStateError);
      await tester.pumpAndSettle();
      expect(find.text('private site content'), findsNothing);
      expect(find.text('guest catalog'), findsOneWidget);
      expect(disposed, 1);
      expect(constructed, 1);
      await tester.pumpWidget(const SizedBox());
      failingAuth.dispose();
    },
  );

  testWidgets(
    'restored cached identity remains hidden until verification succeeds',
    (tester) async {
      final auth = GateAuth(MemorySession())
        ..user = const SiteUser(uid: '42', name: 'Fixture user');
      var constructed = 0;
      await tester.pumpWidget(
        SessionGate(
          auth: auth,
          waiting: () => const MaterialApp(home: Text('checking')),
          guest: () => const MaterialApp(home: Text('guest catalog')),
          site: () {
            constructed++;
            return const MaterialApp(home: Text('private site content'));
          },
        ),
      );
      expect(find.text('checking'), findsOneWidget);
      expect(constructed, 0);
      expect(auth.verifies, 1);
      auth.verification.complete();
      await tester.pumpAndSettle();
      expect(constructed, 1);
      expect(find.text('private site content'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      auth.dispose();
    },
  );
}
