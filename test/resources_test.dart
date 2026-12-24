import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/library/movie_resources.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/magnet_link.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/app/theme.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'javbus_test.dart' show fixture, page, body, client, FixtureAdapter;
import 'support.dart';
import 'resource_search_test.dart' show SearchStub;

import 'package:jnext/features/resource_search/resource_search_repository.dart';

const magnet =
    'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Demo%20%26%20Film&tr=https%3A%2F%2Ftracker.example.test%2Fannounce&tr=udp%3A%2F%2Ftracker.example.test%3A80';
const path = '/ajax/uncledatoolsbyajax.php';
String detail() =>
    '${fixture('detail')}<script>var lang = "zh"; var gid = 12345; var uc = 0; var img = "/pics/cover/demo.jpg";</script>';
CatalogItem movie() => JavbusParser.detail(
  page(detail(), path: '/DEMO-001'),
  'javbus:movie:DEMO-001',
);
JavbusPage fragment(String source) => JavbusPage(
  Uri.parse('$javbusOrigin$path'),
  200,
  html.parse(source),
  source: source,
);

class ResourceRepository extends TestCatalogRepository {
  int calls = 0;
  Future<List<MovieResource>> Function() respond = () async => [
    const MovieResource(
      name: '虚构影片的长文件名：用于窄屏和放大文字回归测试',
      magnet: magnet,
      size: '1.5 GB',
      date: '2026-01-02',
      tags: ['高清', '字幕'],
    ),
  ];
  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) {
    calls++;
    return respond();
  }
}

Future<void> mount(
  WidgetTester tester,
  ResourceRepository repo, {
  double scale = 1,
  SearchStub? search,
  CatalogItem? item,
  Size size = const Size(360, 800),
  bool dark = false,
  bool relatedAfter = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final resourcesKey = GlobalKey<MovieResourcesSliverState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogProvider.overrideWithValue(repo),
        resourceSearchRepositoryProvider.overrideWithValue(
          search ?? SearchStub(),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.material(dark ? AppTheme.dark : AppTheme.light),
        home: FTheme(
          data: dark ? AppTheme.dark : AppTheme.light,
          child: Scaffold(
            body: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                resourcesKey.currentState?.handleScroll(n);
                return false;
              },
              child: CustomScrollView(
                slivers: [
                  const SliverToBoxAdapter(child: SizedBox(height: 1800)),
                  MovieResourcesSliver(
                    key: resourcesKey,
                    movie: item ?? movie(),
                  ),
                  if (relatedAfter)
                    const SliverToBoxAdapter(
                      child: SizedBox(height: 1800, child: Text('相关影片占位')),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('a fresh missing resource control waits for explicit retry', () async {
    var fixed = false;
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.path == path
            ? fixture('resources')
            : fixed
            ? detail()
            : fixture('detail'),
      ),
    );
    final repo = JavbusCatalogRepository(
      MemoryStore(),
      client: client(adapter),
    );
    addTearDown(repo.client.close);
    final item = (await repo.load('javbus:movie:DEMO-001'))!;
    final count = adapter.calls.length;
    await expectLater(
      repo.fetchResources(item),
      throwsA(isA<CatalogFailure>()),
    );
    expect(adapter.calls, hasLength(count));
    fixed = true;
    expect(await repo.fetchResources(item), hasLength(2));
    expect(adapter.calls.skip(count).map((r) => r.uri.path), [
      '/DEMO-001',
      path,
    ]);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  test('resource request uses only actual censored detail variables', () {
    final uri = movie().movieInfo!.resourcesUri!;
    expect(uri.queryParameters, {
      'gid': '12345',
      'lang': 'zh',
      'img': '/pics/cover/demo.jpg',
      'uc': '0',
    });
    expect(
      JavbusParser.detail(
        page(fixture('detail'), path: '/DEMO-001'),
        'javbus:movie:DEMO-001',
      ).movieInfo!.resourcesUri,
      isNull,
    );
    for (final source in [
      detail().replaceAll('uc = 0', 'uc = 1'),
      detail().replaceAll(
        '/pics/cover/demo.jpg',
        'https://other.test/demo.jpg',
      ),
    ]) {
      expect(
        JavbusParser.detail(
          page(source, path: '/DEMO-001'),
          'javbus:movie:DEMO-001',
        ).movieInfo!.resourcesUri,
        isNull,
      );
    }
  });
  test('row fragments retain full decoded magnets, labels, missing fields and deduplication', () {
    final items = JavbusParser.resources(fragment(fixture('resources')));
    expect(items, hasLength(2));
    expect(items.first.magnet, magnet);
    expect(items.first.name, '虚构影片 & 长文件名');
    expect(items.first.tags, ['高清', '字幕']);
    expect(items.first.size, '1.5 GB');
    expect(items.first.date, '2026-01-02');
    expect(items.last.date, isNull);
  });
  test(
    'empty resources, denied access and unrecognized responses remain distinct',
    () {
      expect(JavbusParser.resources(fragment('')), isEmpty);
      expect(
        JavbusParser.resources(
          fragment(
            '<tr><td colspan="4">暫時沒有磁力連結,請等待網友分享!</td></tr><script>ignored()</script>',
          ),
        ),
        isEmpty,
      );
      for (final s in [
        '<h2>权限不足</h2>',
        '<p>unexpected page</p>',
        '<tr><td><a href="magnet:?xt=bad">bad</a></td><td></td><td></td></tr>',
      ]) {
        expect(
          () => JavbusParser.resources(fragment(s)),
          throwsA(isA<CatalogFailure>()),
        );
      }
    },
  );
  test('magnet validation preserves query details and rejects unrelated or malformed URIs', () {
    expect(isMagnetLink(magnet), isTrue);
    expect(
      isMagnetLink(
        'magnet:?xt=urn:btih:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&dn=a+b',
      ),
      isTrue,
    );
    for (final s in [
      'https://example.test/',
      'magnet://host?xt=urn:btih:${'a' * 40}',
      'magnet:?xt=bad',
      '$magnet#fragment',
      '$magnet\n',
      'magnet:?xt=%ZZ',
    ]) {
      expect(isMagnetLink(s), isFalse);
    }
  });
  test('repository sends matching Referer and AJAX parameters, keeps failures retryable without caching', () async {
    var failure = false;
    final adapter = FixtureAdapter(
      (r) => r.uri.path == path
          ? failure
                ? body('unavailable', status: 503)
                : body(fixture('resources'))
          : body(detail()),
    );
    final repo = JavbusCatalogRepository(
      MemoryStore(),
      client: client(adapter),
    );
    addTearDown(repo.client.close);
    final item = await repo.load('javbus:movie:DEMO-001');
    expect((await repo.fetchResources(item!)), hasLength(2));
    final request = adapter.calls.last;
    expect(request.headers['referer'], '$javbusOrigin/DEMO-001');
    expect(request.headers['X-Requested-With'], 'XMLHttpRequest');
    expect(request.uri.queryParameters['gid'], '12345');
    expect(
      int.parse(request.uri.queryParameters['floor']!),
      inInclusiveRange(1, 1000),
    );
    failure = true;
    await expectLater(
      repo.fetchResources(item),
      throwsA(isA<CatalogFailure>()),
    );
    failure = false;
    expect(await repo.fetchResources(item), hasLength(2));
    expect(adapter.calls.where((r) => r.uri.path == path), hasLength(3));
    expect(repo.find(item.id)!.movieInfo, isNull);
  });
  test(
    'platform bridge passes the original magnet and surfaces missing handlers',
    () async {
      const channel = MethodChannel('io.github.jnext/actions');
      final received = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            received.add(call);
            throw PlatformException(code: 'no_handler');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await expectLater(
        const PlatformActions().openMagnet(magnet),
        throwsA(isA<PlatformException>()),
      );
      expect(received.single.arguments, magnet);
      await expectLater(
        const PlatformActions().openMagnet('https://example.test/'),
        throwsArgumentError,
      );
      expect(received, hasLength(1));
    },
  );
  testWidgets(
    'resource request is lazy, copy and open use the selected full URI; large text fits',
    (tester) async {
      final repo = ResourceRepository();
      String? clipboard, opened;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
      const channel = MethodChannel('io.github.jnext/actions');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            opened = call.arguments as String;
            throw PlatformException(code: 'no_handler');
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      await mount(tester, repo, scale: 1.6);
      expect(repo.calls, 0);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1900));
      await tester.pumpAndSettle();
      expect(repo.calls, 1);
      await tester.ensureVisible(find.byTooltip('复制磁力'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('复制磁力'));
      await tester.pumpAndSettle();
      expect(clipboard, magnet);
      expect(find.text('已复制'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开应用'));
      await tester.pumpAndSettle();
      expect(opened, magnet);
      expect(find.text('未找到可处理磁力链接的应用，可先复制链接'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'resource failure retries in place; disposal ignores late completion',
    (tester) async {
      final repo = ResourceRepository()
        ..respond = () async => throw const CatalogFailure('资源测试失败');
      await mount(tester, repo);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1900));
      await tester.pumpAndSettle();
      expect(find.text('资源加载失败'), findsOneWidget);
      repo.respond = () async => [];
      await tester.ensureVisible(find.text('资源加载失败'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 350));
      await tester.pumpAndSettle();
      expect(repo.calls, 1);
      final retry = find.byTooltip('重新加载资源');
      await tester.scrollUntilVisible(retry, 100);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(repo.calls, 2);
      await tester.scrollUntilVisible(find.text('暂时没有可用资源'), 100);
      await tester.pumpAndSettle();
      expect(find.text('暂时没有可用资源'), findsOneWidget);
      final pending = Completer<List<MovieResource>>();
      repo.respond = () => pending.future;
      await tester.pumpWidget(const SizedBox());
      await mount(tester, repo);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1900));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      pending.complete([]);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'resource filters intersect explicit tags locally and reset without fetching',
    (tester) async {
      final repo = ResourceRepository()
        ..respond = () async => [
          for (final (name, tags) in [
            ('两者兼具', ['高清', '字幕']),
            ('仅高清', ['高清']),
            ('仅字幕', ['字幕']),
            ('文件名含高清字幕但无标签', <String>[]),
          ])
            MovieResource(
              name: name,
              magnet:
                  'magnet:?xt=urn:btih:${name.codeUnits.fold<int>(0, (sum, c) => sum + c).toRadixString(16).padLeft(40, '0')}',
              tags: tags,
            ),
        ];
      await mount(tester, repo, scale: 1.6);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1900));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(TextButton, '高清'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '高清'));
      await tester.pumpAndSettle();
      expect(find.text('两者兼具'), findsOneWidget);
      expect(find.text('仅高清'), findsOneWidget);
      expect(find.text('仅字幕'), findsNothing);
      expect(find.text('文件名含高清字幕但无标签'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, '字幕'));
      await tester.pumpAndSettle();
      expect(find.text('两者兼具'), findsOneWidget);
      expect(find.text('仅高清'), findsNothing);
      expect(find.text('1 / 4 项'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '高清'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 4 项'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('仅字幕'), 100);
      expect(find.text('仅字幕'), findsOneWidget);
      await tester.ensureVisible(find.text('重置'));
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('文件名含高清字幕但无标签'), 100);
      expect(find.text('文件名含高清字幕但无标签'), findsOneWidget);
      expect(repo.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
