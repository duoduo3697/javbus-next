import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/app/app.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_editor.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/site_post_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/forum_models.dart';

import 'javbus_test.dart' show FixtureAdapter, body;
import 'auth_test.dart' show userPage;
import 'remaining_protocol_test.dart' show authenticated, postForm;
import 'support.dart';

class DelayedPermission extends SitePostRepository {
  DelayedPermission(super.account, super.store);
  final response = Completer<SitePostForm>();
  @override
  Future<SitePostForm> prepare(ForumBoard board) => response.future;
}

void main() {
  for (final permitted in [true, false]) {
    testWidgets(
      'site composer preserves drafts when opening the draft box; permitted=$permitted',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 892);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final adapter = FixtureAdapter(
          (r) => body(
            r.uri.path == '/forum/'
                ? userPage('123')
                : permitted
                ? postForm
                : '<div id="messagetext">权限不足</div>',
          ),
        );
        final auth = await authenticated(adapter);
        addTearDown(auth.dispose);
        final store = MemoryStore();
        const oldKey = 'javbus:user:123:37:post:';
        const oldDraft =
            '{"title":"既有草稿","body":"不要覆盖","boardId":37,"operation":"topic"}';
        if (!permitted) store.drafts[oldKey] = oldDraft;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              preferencesProvider.overrideWithValue(prefs),
              localStoreProvider.overrideWithValue(store),
              authRepositoryProvider.overrideWithValue(auth),
              sitePostProvider.overrideWithValue(
                SitePostRepository(SiteAccountRepository(auth), store),
              ),
            ],
            child: const JNextApp(initialLocation: '/me'),
          ),
        );
        await tester.pumpAndSettle();
        GoRouter.of(tester.element(find.byType(TabBar).last))
            .push('/forum/compose/37');
        await tester.pumpAndSettle();
        if (!permitted) {
          expect(find.text('权限不足'), findsOneWidget);
          await tester.tap(find.text('草稿箱'));
          await tester.pumpAndSettle();
          expect(find.text('既有草稿'), findsOneWidget);
          expect(store.drafts[oldKey], oldDraft);
          expect(adapter.calls.where((r) => r.method == 'POST'), isEmpty);
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          return;
        }
        expect(
          find.byType(EditableText),
          findsNWidgets(2),
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((w) => w.data)
              .join(' | '),
        );
        await tester.enterText(find.byType(EditableText).first, '尚未发布的主题');
        await tester.enterText(find.byType(EditableText).at(1), '保留当前输入');
        await tester.tap(find.text('草稿箱'));
        await tester.pumpAndSettle();
        expect(find.text('本地'), findsOneWidget);
        expect(find.text('尚未发布的主题'), findsOneWidget);
        expect(store.drafts.values.any((v) => v.contains('保留当前输入')), isTrue);
        expect(adapter.calls.where((r) => r.method == 'POST'), isEmpty);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .controller
              .text,
          '尚未发布的主题',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }
  testWidgets(
    'permission result survives a list rebuild and never opens an unauthorized editor',
    (tester) async {
      final auth = await authenticated(FixtureAdapter((_) => body('')));
      addTearDown(auth.dispose);
      final store = MemoryStore();
      final repository = DelayedPermission(SiteAccountRepository(auth), store),
          visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (c, s) => FTheme(
              data: AppTheme.light,
              child: Scaffold(
                body: ValueListenableBuilder(
                  valueListenable: visible,
                  builder: (context, value, _) => value
                      ? Consumer(
                          builder: (context, ref, _) => TextButton(
                            onPressed: () => checkPostAccess(
                              context,
                              ref,
                              ForumBoard.discussion,
                            ),
                            child: const Text('发帖'),
                          ),
                        )
                      : const Text('列表已刷新'),
                ),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            sitePostProvider.overrideWithValue(repository),
            forumReadRepositoryProvider.overrideWithValue(
              JavbusForumRepository(auth.client),
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.material(AppTheme.light),
            routerConfig: router,
          ),
        ),
      );
      await tester.tap(find.text('发帖'));
      visible.value = false;
      await tester.pump();
      repository.response.completeError(const CatalogFailure('站点拒绝发帖'));
      await tester.pumpAndSettle();
      expect(find.text('发帖到'), findsNothing);
      expect(find.text('站点拒绝发帖'), findsOneWidget);
      expect(find.text('发布到网站'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
    },
  );
}
