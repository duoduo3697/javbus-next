import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/profile/site_links_page.dart';
import 'package:jnext/shared/data/site_links.dart';
import 'package:jnext/shared/widgets/content_tag.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/widgets/site_link_opener.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'javbus_test.dart' show client, body, FixtureAdapter;
import 'site_links_test.dart' show announcement;
import 'forum_live_flow_test.dart' show mount;
import 'post_detail_tools_test.dart' show ToolsSite;
import 'support.dart';

class LinkPlatform extends PlatformActions {
  final opened = <Uri>[];
  @override
  Future<void> openExternal(Uri uri) async {
    opened.add(uri);
  }
}

void main() {
  testWidgets(
    'explicit author-page route overrides saved position and can return to all replies',
    (tester) async {
      final site = ToolsSite();
      addTearDown(site.transport.close);
      final store = MemoryStore();
      const position =
          '{"pid":"201","page":"https://www.javbus.com/forum/forum.php?mod=viewthread&tid=101&page=1","offset":0}';
      store.values['forum-reading/javbus:post:101'] = position;
      await mount(tester, site, store, const Size(412, 892));
      GoRouter.of(tester.element(find.byType(PostTile).first))
          .push('/post/javbus:post:101?page=2&author=77');
      await tester.pumpAndSettle();
      final state = tester.state<RemotePostReaderState>(
        find.byType(RemotePostReader),
      );
      expect(state.reader.current?.queryParameters['page'], '2');
      expect(state.onlyAuthor, isTrue);
      expect(find.text('看全部'), findsOneWidget);
      expect(store.values['forum-reading/javbus:post:101'], position);
      await tester.tap(find.text('看全部'));
      await tester.pumpAndSettle();
      expect(state.onlyAuthor, isFalse);
      expect(state.reader.current?.queryParameters['authorid'], isNull);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets('domain settings add and validate at $size dark=$dark', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final transport = client(
          FixtureAdapter((_) => body(announcement(['fresh.example.test']))),
        );
        addTearDown(transport.close);
        final links = SiteLinks(prefs, transport);
        await links.add('${'a' * 63}.${'b' * 63}.example.test');
        final theme = dark ? AppTheme.dark : AppTheme.light;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [siteLinksProvider.overrideWithValue(links)],
            child: MaterialApp(
              theme: AppTheme.material(theme),
              home: FTheme(data: theme, child: const SiteLinksPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('刷新域名'), findsNothing);
        await tester.drag(find.byType(ListView), const Offset(0, 400));
        await tester.pumpAndSettle();
        expect(links.domains.containsKey('fresh.example.test'), isTrue);
        await tester.enterText(find.byType(EditableText), 'not a domain');
        await tester.ensureVisible(find.widgetWithText(FButton, '添加域名'));
        await tester.tap(find.widgetWithText(FButton, '添加域名'));
        await tester.pumpAndSettle();
        expect(find.text('请输入有效的域名或 http/https 地址'), findsOneWidget);
        await tester.enterText(
          find.byType(EditableText),
          'https://www.custom.example.test/star/fixture',
        );
        await tester.ensureVisible(find.widgetWithText(FButton, '添加域名'));
        await tester.tap(find.widgetWithText(FButton, '添加域名'));
        await tester.pumpAndSettle();
        expect(links.domains['custom.example.test']?.source, 'manual');
        expect(find.text('主域名'), findsOneWidget);
        expect(find.textContaining('固定'), findsNothing);
        expect(find.text('手动添加'), findsOneWidget);
        expect(find.text('主页公告'), findsOneWidget);
        expect(find.text('初始地址'), findsOneWidget);
        expect(find.byTooltip('移除 javbus.com'), findsNothing);
        Finder domainTag(String host) =>
            find.byWidgetPredicate((w) => w is ContentTag && w.label == host);
        expect(
          tester.getSize(domainTag('javbus.com')),
          tester.getSize(domainTag('custom.example.test')),
        );
        for (final host in [
          'javbus.com',
          'seedmm.casa',
          'custom.example.test',
        ]) {
          final text = find.descendant(
            of: domainTag(host),
            matching: find.byType(Text),
          );
          expect(
            tester.getCenter(text).dx,
            closeTo(tester.getCenter(domainTag(host)).dx, .01),
          );
        }

        await tester.ensureVisible(find.byTooltip('移除 custom.example.test'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('移除 custom.example.test'));
        await tester.pumpAndSettle();
        expect(find.text('移除此域名？'), findsNothing);
        expect(links.domains.containsKey('custom.example.test'), isFalse);
        expect(links.domains.containsKey('javbus.com'), isTrue);

        expect(tester.takeException(), isNull);
        expect(
          SiteLinks(
            prefs,
            transport,
          ).domains.containsKey('custom.example.test'),
          isFalse,
        );
      });
    }
  }

  Future<void> mountLink(
    WidgetTester tester,
    SiteLinks links,
    LinkPlatform platform,
    String url,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => openSiteLink(context, ref, Uri.parse(url)),
                child: const Text('打开测试链接'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/item/:id',
          builder: (_, s) =>
              Scaffold(body: Text('目标 ${s.pathParameters['id']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          siteLinksProvider.overrideWithValue(links),
          platformActionsProvider.overrideWithValue(platform),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开测试链接'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'announcement resolves unknown alias; click navigates without requesting alias host',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final adapter = FixtureAdapter(
        (_) => body(announcement(['unknown.example.test'])),
      );
      final transport = client(adapter);
      addTearDown(transport.close);
      final links = SiteLinks(prefs, transport);
      final platform = LinkPlatform();
      await mountLink(
        tester,
        links,
        platform,
        'https://unknown.example.test/star/fixture',
      );
      expect(find.text('目标 javbus:actress:fixture'), findsOneWidget);
      expect(platform.opened, isEmpty);
      expect(adapter.calls.length, 1);
      expect(adapter.calls.single.uri.host, 'www.javbus.com');
    },
  );

  testWidgets(
    'offline unknown alias needs explicit registration; ordinary external link stays external',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final transport = client(
        FixtureAdapter((_) => body('unavailable', status: 503)),
      );
      addTearDown(transport.close);
      final links = SiteLinks(prefs, transport);
      final platform = LinkPlatform();
      await mountLink(
        tester,
        links,
        platform,
        'https://custom.example.test/star/fixture',
      );
      expect(find.text('识别为站内链接？'), findsOneWidget);
      expect(links.domains.containsKey('custom.example.test'), isFalse);
      await tester.tap(find.text('添加并打开'));
      await tester.pumpAndSettle();
      expect(find.text('目标 javbus:actress:fixture'), findsOneWidget);
      expect(links.domains.containsKey('custom.example.test'), isTrue);
      await mountLink(
        tester,
        links,
        platform,
        'https://external.example.test/about',
      );
      expect(platform.opened.single.host, 'external.example.test');
    },
  );
}
