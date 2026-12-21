import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/features/search/search_page.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'search_scope_test.dart' show SearchCatalog;
import 'support.dart';

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'code tap searches movies and preserves reader $size dark=$dark',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final site = ForumFixtureSite()
            ..threadMarkup = threadFixture(next: false)
                .replaceFirst('虚构首楼正文', '虚构首楼 abp123 与 FC2-PPV-1234567');
          addTearDown(site.transport.close);
          SharedPreferences.setMockInitialValues({
            'search.scope': 'forum',
            'library.movieRange': 'magnet',
            'theme': dark ? 'dark' : 'light',
          });
          final prefs = await SharedPreferences.getInstance();
          final catalog = SearchCatalog();
          final store = MemoryStore();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                preferencesProvider.overrideWithValue(prefs),
                localStoreProvider.overrideWithValue(store),
                catalogProvider.overrideWithValue(catalog),
                forumReadRepositoryProvider.overrideWithValue(
                  JavbusForumRepository(site.transport),
                ),
              ],
              child: const JNextApp(initialLocation: '/post/javbus:post:101'),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            catalog.queries,
            isEmpty,
            reason: 'Recognizing text must not search',
          );
          final reader = tester.state<RemotePostReaderState>(
            find.byType(RemotePostReader),
          );
          final paragraph = find.byWidgetPredicate(
            (w) =>
                w is Text &&
                (w.textSpan?.toPlainText().contains('虚构首楼 abp123') ?? false),
          );
          expect(paragraph, findsOneWidget);
          final text = tester.widget<Text>(paragraph).textSpan! as TextSpan;
          final code = text.children!.whereType<TextSpan>().singleWhere(
            (s) => s.text == 'abp123',
          );
          final offset = reader.scroll.offset;
          // Invoke the exact inline recognizer; device checks cover physical tapping.
          (code.recognizer! as TapGestureRecognizer).onTap!();
          await tester.pumpAndSettle();
          expect(find.byType(SearchPage), findsOneWidget);
          expect(find.text('片源库'), findsNothing);
          expect(find.byTooltip('筛选影片'), findsOneWidget);
          expect(find.text('已有磁力'), findsOneWidget);
          expect(catalog.queries, hasLength(1));
          expect(catalog.queries.single.keyword, 'ABP-123');
          expect(catalog.queries.single.movieRange, MovieRange.magnet);
          expect(catalog.queries.single.kind, ContentKind.movie);
          expect(prefs.getString('search.scope'), 'forum');
          GoRouter.of(tester.element(find.byType(SearchPage))).pop();
          await tester.pumpAndSettle();
          expect(tester.state(find.byType(RemotePostReader)), same(reader));
          expect(reader.scroll.offset, offset);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
