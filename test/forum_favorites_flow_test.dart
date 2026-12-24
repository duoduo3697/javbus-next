import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/forum_reading_bar.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_favorites_test.dart';
import 'support.dart';

void main() {
  Future<(ForumFavoriteFixture, MemoryStore)> openFavorites(
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({'mainEntry': '/favorites'});
    final prefs = await SharedPreferences.getInstance();
    final f = ForumFavoriteFixture();
    await f.initialize();
    addTearDown(f.close);
    final store = MemoryStore();
    final forum = JavbusForumRepository(f.transport);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          localStoreProvider.overrideWithValue(store),
          authRepositoryProvider.overrideWithValue(f.auth),
          forumReadRepositoryProvider.overrideWithValue(forum),
          catalogProvider.overrideWithValue(
            JavbusCatalogRepository(store, client: f.transport, forum: forum),
          ),
        ],
        child: const JNextApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('帖子').first);
    await tester.pumpAndSettle();
    expect(f.listReads, 0);
    expect(f.posts, isEmpty);
    expect(find.text('账号收藏 · 下拉同步'), findsNothing);
    expect(find.text('暂无收藏'), findsOneWidget);
    await tester.drag(
      find.byKey(const PageStorageKey('favorites-post')),
      const Offset(0, 450),
    );
    await tester.pumpAndSettle();
    expect(f.listReads, 2);
    expect(find.byType(PostTile), findsNWidgets(2));
    expect(find.text('站内帖子收藏'), findsNothing);
    expect(find.text('收藏于 2026-11-20 22:52'), findsNWidgets(2));
    expect(
      tester.getSize(find.byType(PostTile).first).width,
      lessThanOrEqualTo(760),
    );

    return (f, store);
  }

  testWidgets(
    'only the missing thread offers removal, keep is read-only and cancel removes once',
    (tester) async {
      final (f, store) = await openFavorites(tester);
      f.threadError = '抱歉，指定的主題不存在，可能已被刪除或正在被審核';
      final target = find.text('虚构收藏 101');
      for (final action in ['保留收藏', '取消收藏']) {
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(find.text('取消收藏？'), findsOneWidget);
        expect(find.textContaining('可能已被删除或正在审核'), findsOneWidget);
        expect(f.posts, isEmpty);
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
      }
      expect(f.posts.length, 1);
      expect(target, findsNothing);
      expect(await store.favorites(owner: 'javbus:user:42'), {
        'javbus:post:102',
      });
    },
  );
  testWidgets(
    'outside favorites a missing thread shows a retry without a remove action',
    (tester) async {
      final (f, _) = await openFavorites(tester);
      f.threadError = '抱歉，指定的主题不存在，可能已被删除或正在审核';
      GoRouter.of(tester.element(find.byType(PostTile).first))
          .push('/post/javbus:post:101');
      await tester.pumpAndSettle();
      expect(find.text('取消收藏？'), findsNothing);
      expect(find.textContaining('可能已被删除或正在审核'), findsOneWidget);
      f.threadError = null;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('虚构帖子正文'), findsOneWidget);
      expect(f.posts, isEmpty);
    },
  );

  for (final error in ['当前无权查看该主题', '页面未找到', '登录后查看指定的主题不存在']) {
    testWidgets('no removal for $error', (tester) async {
      final (f, _) = await openFavorites(tester);
      f.threadError = error;
      await tester.tap(find.text('虚构收藏 101'));
      await tester.pumpAndSettle();
      expect(find.text('取消收藏？'), findsNothing);
      expect(f.posts, isEmpty);
    });
  }
  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    testWidgets(
      'account post favorites sync only on pull and cancellation persists at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final (f, store) = await openFavorites(tester);
        await tester.tap(find.byType(PostTile).first);
        await tester.pumpAndSettle();
        expect(find.text('虚构帖子正文'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(ForumAvatar), findsNothing);
        expect(find.text('网站建议'), findsNothing);
        expect(find.textContaining('虚构作者'), findsNothing);
        final router = GoRouter.of(tester.element(find.byType(PostTile).first));
        router.push('/post/javbus:post:103');
        await tester.pumpAndSettle();
        final favorite = find.byType(FavoriteButton);
        expect(favorite, findsOneWidget);
        expect(
          find.descendant(of: find.byType(ForumReadingBar), matching: favorite),
          findsOneWidget,
        );
        expect(tester.getSize(favorite), const Size(48, 48));
        expect(
          tester.getTopLeft(favorite).dx,
          greaterThan(tester.getTopRight(find.byTooltip('写回复')).dx),
        );
        await tester.tap(find.byTooltip('收藏'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('取消收藏'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('虚构收藏 103'), findsOneWidget);
        expect(find.byType(PostTile), findsNWidgets(3));
        expect(
          tester.widget<PostTile>(find.byType(PostTile).first).item.id,
          'javbus:post:103',
        );
        await tester.drag(
          find.byKey(const PageStorageKey('favorites-post')),
          const Offset(0, 450),
        );
        await tester.pumpAndSettle();
        expect(find.text('虚构收藏 103'), findsOneWidget);
        expect(find.byType(ForumAvatar), findsNothing);
        expect(
          tester.widget<PostTile>(find.byType(PostTile).first).item.id,
          'javbus:post:103',
        );
        expect(find.text('收藏于 2026-12-05 10:30:12'), findsOneWidget);
        await tester.tap(find.text('虚构收藏 101'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('取消收藏'));
        await tester.pumpAndSettle();
        expect(f.posts.length, 2);
        expect(f.ids, isNot(contains(101)));
        expect(find.byTooltip('收藏'), findsOneWidget);
        expect(await store.favorites(owner: 'javbus:user:42'), {
          'javbus:post:102',
          'javbus:post:103',
        });
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(PostTile), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
