import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_favorites_test.dart';
import 'support.dart';

void main() {
  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    testWidgets(
      'account post favorites sync only on pull and cancellation persists at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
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
                JavbusCatalogRepository(
                  store,
                  client: f.transport,
                  forum: forum,
                ),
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
        await tester.tap(find.byType(PostTile).first);
        await tester.pumpAndSettle();
        expect(find.text('虚构帖子正文'), findsOneWidget);
        await tester.tap(find.byTooltip('取消收藏'));
        await tester.pumpAndSettle();
        expect(f.posts.length, 1);
        expect(f.ids, isNot(contains(101)));
        expect(find.byTooltip('收藏'), findsOneWidget);
        expect(await store.favorites(owner: 'javbus:user:42'), {
          'javbus:post:102',
        });
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(PostTile), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
