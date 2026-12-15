import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/app_feedback.dart';

import 'support.dart';

class FailingReadCatalog extends TestCatalogRepository {
  int requests = 0;
  bool failFirst = true, failNext = true;
  @override
  Future<ContentPage> fetch(FeedQuery q, int page, {Uri? pageUrl}) async {
    requests++;
    if ((page == 0 && failFirst) || (page > 0 && failNext)) {
      throw const CatalogNetworkFailure('private server error');
    }
    return ContentPage([
      for (var i = 0; i < (page == 0 ? 20 : 1); i++)
        CatalogItem(
          id: 'movie-$page-$i',
          kind: ContentKind.movie,
          title: '影片 $page-$i',
          subtitle: '',
          body: '',
        ),
    ], page == 0 ? 1 : null);
  }
}

Future<void> mountRead(WidgetTester tester, FailingReadCatalog repo) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogProvider.overrideWithValue(repo),
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(MemoryStore()),
      ],
      child: MaterialApp(
        theme: AppTheme.material(AppTheme.light),
        builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
        home: const Scaffold(
          body: ContentFeed(query: FeedQuery(ContentKind.movie)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'read failure is short-lived and pull retries without a persistent action',
    (tester) async {
      final repo = FailingReadCatalog();
      await mountRead(tester, repo);
      expect(find.text('暂时无法连接，请检查网络'), findsOneWidget);
      expect(find.text('private server error'), findsNothing);
      expect(find.text('重试'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.byKey(const ValueKey('app-feedback')), findsNothing);
      expect(repo.requests, 1);
      repo.failFirst = false;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(find.byType(ItemCard), findsWidgets);
      expect(repo.requests, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'pagination waits for a NEW upward drag, retries once and retains the list',
    (tester) async {
      final repo = FailingReadCatalog()..failFirst = false;
      await mountRead(tester, repo);
      final scroll = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      final state = tester.state<ScrollableState>(find.byType(Scrollable).last);
      state.position.jumpTo(state.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(repo.requests, 2);
      expect(find.text('后续内容加载失败，再次上滑重试'), findsOneWidget);
      final offset = state.position.pixels;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(repo.requests, 2);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(repo.requests, 3);
      expect(state.position.pixels, greaterThanOrEqualTo(offset - 1));
      repo.failNext = false;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(repo.requests, 4);
      expect(find.text('影片 1-0'), findsOneWidget);
      expect(find.byKey(const ValueKey('app-feedback')), findsNothing);
      expect(scroll.physics, isA<AlwaysScrollableScrollPhysics>());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'error lifetime is owned by its overlay, and rebuilding does not announce again',
    (tester) async {
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: FTheme(
            data: AppTheme.dark,
            child: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: rebuild,
                builder: (_, value, _) => const ReadFailureNotice(
                  error: CatalogFailure('internal'),
                  revision: 1,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('app-feedback')), findsOneWidget);
      rebuild.value++;
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      rebuild.value++;
      await tester.pump();
      expect(find.byKey(const ValueKey('app-feedback')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}
