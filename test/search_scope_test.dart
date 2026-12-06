import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/search/search_page.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/widgets/app_menu.dart';

import 'support.dart';

class SearchCatalog extends TestCatalogRepository {
  final queries = <FeedQuery>[];
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    queries.add(query);
    return const ContentPage([], null);
  }
}

Future<void> select(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('选择搜索范围'));
  await tester.pumpAndSettle();
  expect(find.byType(AppMenuList<SearchScope>), findsOneWidget);
  final trigger = tester.getRect(find.byType(AppMenuSelect<SearchScope>));
  final popup = tester.getRect(find.byKey(const ValueKey('app-menu-surface')));
  expect(popup.width, closeTo(trigger.width, .01));
  expect(popup.left, closeTo(trigger.left, .01));
  expect(
    trigger.left,
    closeTo(tester.getRect(find.byType(FTextField)).left, .01),
  );
  expect(
    trigger.right,
    closeTo(tester.getRect(find.byType(VerticalDivider).first).left, .01),
  );
  expect(
    find.descendant(
      of: find.byType(AppMenuList<SearchScope>),
      matching: find.byIcon(FLucideIcons.check),
    ),
    findsNothing,
  );
  await tester.tap(
    find.descendant(
      of: find.byType(AppMenuList<SearchScope>),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

Widget app(
  SharedPreferences prefs,
  SearchCatalog catalog, {
  String initial = '/',
}) => ProviderScope(
  overrides: [
    preferencesProvider.overrideWithValue(prefs),
    localStoreProvider.overrideWithValue(MemoryStore()),
    catalogProvider.overrideWithValue(catalog),
  ],
  child: JNextApp(initialLocation: initial),
);

void main() {
  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'integrated scope, independent histories and persisted choice at $size with large text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({
          'history.library': ['片源历史'],
          'history.forum': ['论坛历史'],
        });
        final prefs = await SharedPreferences.getInstance();
        final catalog = SearchCatalog();
        // A forum entry cannot override the user's default/last selection.
        await tester.pumpWidget(app(prefs, catalog, initial: '/forum'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('搜索'));
        await tester.pumpAndSettle();
        expect(find.text('片源库'), findsOneWidget);
        expect(find.text('片源历史'), findsOneWidget);
        final historyTag = find.widgetWithText(ContentTag, '片源历史');
        expect(tester.getSize(historyTag).height, greaterThanOrEqualTo(48));
        expect(
          tester.widget<Text>(find.text('片源历史')).style!.fontSize,
          lessThan(tester.widget<Text>(find.text('最近搜索')).style!.fontSize!),
        );
        final chooser = find.byTooltip('选择搜索范围');
        expect(
          find.ancestor(of: chooser, matching: find.byType(FTextField)),
          findsOneWidget,
        );
        expect(tester.getSize(chooser).height, greaterThanOrEqualTo(48));
        await select(tester, '论坛');
        expect(prefs.getString('search.scope'), 'forum');
        expect(find.text('论坛历史'), findsOneWidget);
        expect(find.text('片源历史'), findsNothing);
        await tester.tap(find.byTooltip('清空当前搜索历史'));
        await tester.pumpAndSettle();
        expect(prefs.getStringList('history.forum'), isEmpty);
        expect(prefs.getStringList('history.library'), ['片源历史']);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(SearchPage)),
        );
        for (final mode in [ThemeMode.dark, ThemeMode.light]) {
          await container.read(themeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await tester.tap(chooser);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(
            find.descendant(
              of: find.byType(AppMenuList<SearchScope>),
              matching: find.text('论坛'),
            ),
          );
          await tester.pumpAndSettle();
        }
        // Reconstruct the app and providers, preserving only stored preferences.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await tester.pumpWidget(app(prefs, catalog));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('搜索'));
        await tester.pumpAndSettle();
        expect(find.text('论坛'), findsOneWidget);
        expect(find.text('搜索讨论、互助和网站建议'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'switching scope retains the keyword and submits to the selected domain once',
    (tester) async {
      SharedPreferences.setMockInitialValues({'search.scope': 'unexpected'});
      final prefs = await SharedPreferences.getInstance();
      final catalog = SearchCatalog();
      await tester.pumpWidget(app(prefs, catalog));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('片源库'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), ' 同一关键词 ');
      await tester.tap(find.byTooltip('提交搜索'));
      await tester.pumpAndSettle();
      await select(tester, '论坛');
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '同一关键词',
      );
      expect(
        catalog.queries.where((q) => q.keyword.isNotEmpty).map((q) => q.kind),
        [ContentKind.movie, ContentKind.post],
      );
      expect(
        catalog.queries
            .where((q) => q.keyword.isNotEmpty)
            .every((q) => q.keyword == '同一关键词'),
        isTrue,
      );
      await select(tester, '论坛');
      expect(catalog.queries.where((q) => q.keyword.isNotEmpty), hasLength(2));
      expect(prefs.getStringList('history.library'), ['同一关键词']);
      expect(prefs.getStringList('history.forum'), ['同一关键词']);
    },
  );
}
