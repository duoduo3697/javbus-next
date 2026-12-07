import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/post_entry.dart';
import 'package:jnext/features/forum/site_post_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'javbus_test.dart' show FixtureAdapter, body;
import 'remaining_protocol_test.dart' show authenticated;
import 'support.dart';

class PendingPost extends SitePostRepository {
  PendingPost(super.account, super.store);
  var result = Completer<SitePostForm>();
  int reads = 0;
  @override
  Future<SitePostForm> prepare(ForumBoard board) {
    reads++;
    return result.future;
  }
}

Future<PendingPost> mount(WidgetTester tester) async {
  final auth = await authenticated(FixtureAdapter((_) => body('')));
  addTearDown(auth.dispose);
  final repository = PendingPost(SiteAccountRepository(auth), MemoryStore());
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(body: PostEntry()),
      ),
      GoRoute(
        path: '/forum/compose/:id',
        builder: (_, _) => const Scaffold(body: Text('编辑器已打开')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        sitePostProvider.overrideWithValue(repository),
      ],
      child: FTheme(
        data: AppTheme.light,
        child: MaterialApp.router(
          theme: AppTheme.material(AppTheme.light),
          routerConfig: router,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(PostEntry), findsOneWidget);
  await tester.tap(find.byType(PostEntry));
  await tester.pumpAndSettle();
  return repository;
}

SitePostForm form() => SitePostForm(
  owner: 'javbus:user:123',
  revision: 1,
  board: ForumBoard.discussion,
  page: Uri.parse('https://www.javbus.com/forum/forum.php'),
  action: Uri.parse('https://www.javbus.com/forum/forum.php'),
  fields: const {},
  categories: const {},
);

void main() {
  testWidgets(
    'permission selection blocks duplicates and cancellation discards a late form',
    (tester) async {
      final repository = await mount(tester);
      expect(find.text('发帖到'), findsNothing);
      await tester.tap(find.text('讨论'));
      await tester.pump();
      expect(find.text('正在读取权限…'), findsOneWidget);
      await tester.tap(find.text('互助'));
      await tester.pump();
      expect(repository.reads, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      repository.result.complete(form());
      await tester.pumpAndSettle();
      expect(find.text('编辑器已打开'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'permission failure stays in the menu and one retry opens the editor',
    (tester) async {
      final repository = await mount(tester);
      await tester.tap(find.text('讨论'));
      await tester.pump();
      repository.result.completeError(const CatalogFailure('站点暂不可用'));
      await tester.pumpAndSettle();
      expect(find.text('站点暂不可用'), findsOneWidget);
      expect(find.text('编辑器已打开'), findsNothing);
      repository.result = Completer<SitePostForm>();
      await tester.tap(find.text('讨论'));
      await tester.pump();
      repository.result.complete(form());
      await tester.pumpAndSettle();
      expect(repository.reads, 2);
      expect(find.text('编辑器已打开'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
