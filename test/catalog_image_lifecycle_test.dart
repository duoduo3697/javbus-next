import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/features/search/movie_search_controller.dart';
import 'package:jnext/features/search/movie_search_results.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/image_retention.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'forum_image_status_test.dart' show normalImage;
import 'movie_detail_layout_test.dart' show MovieLayoutRepository;
import 'resume_experience_test.dart' show themed;
import 'support.dart' show MemoryStore;
import 'unified_search_test.dart' show SearchLanes;

const _page = 'https://www.javbus.com/DEMO-001';
const _url = 'https://images.example.test/cover.jpg';

// Keep the production image providers, cache coalescing and both Dio adapters.
// Hold the response headers until the request is aborted or the test ends.
class _Network extends HttpOverrides {
  final requests = <_Request>[];
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
  int peak = 0;
}

class _Client implements HttpClient {
  _Client(this.network);
  final _Network network;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    expectSync(method, 'GET');
    final request = _Request(url);
    network.requests.add(request);
    final active = network.requests
        .where((r) => !r._response.isCompleted)
        .length;
    if (active > network.peak) network.peak = active;
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers implements HttpHeaders {
  final values = <String, Object>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.uri);
  @override
  final Uri uri;
  @override
  final _Headers headers = _Headers();
  final _response = Completer<HttpClientResponse>();
  bool aborted = false;
  @override
  Future<HttpClientResponse> close() => _response.future;
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    aborted = true;
    finish();
  }

  void finish() {
    if (!_response.isCompleted) {
      _response.completeError(const SocketException('offline'));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Disk extends DiskCache {
  _Disk() : super(() async => throw UnimplementedError());
  Completer<Uint8List?>? gate;
  int reads = 0;
  @override
  Future<Uint8List?> read(String key) async {
    reads++;
    return gate?.future;
  }
}

void main() {
  late _Network network;
  late _Disk disk;
  late ProviderContainer container;

  Future<void> setup(WidgetTester tester, {bool withDisk = true}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = HttpOverrides.current;
    network = _Network();
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = previous);
    disk = _Disk();
    SharedPreferences.setMockInitialValues({'movieCardGestureHint': true});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(MemoryStore()),
        catalogProvider.overrideWithValue(MovieLayoutRepository()),
        if (withDisk) diskCacheProvider.overrideWithValue(disk),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => PaintingBinding.instance.imageCache.clear());
  }

  Future<void> mount(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: themed(child)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 30));
  }

  Future<void> leave(WidgetTester tester) async {
    await mount(tester, const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pump();
  }

  Future<int> finish(WidgetTester tester) async {
    final aborted = network.requests.where((r) => r.aborted).length;
    for (final r in network.requests) {
      r.finish();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return aborted;
  }

  Future<ScrollPosition> mountGrid(
    WidgetTester tester,
    bool search,
    int count,
  ) async {
    final items = [
      for (var i = 0; i < count; i++)
        CatalogItem(
          id: 'javbus:movie:DEMO-$i',
          kind: ContentKind.movie,
          title: 'DEMO-$i',
          subtitle: '',
          body: '',
          pageUrl: 'https://www.javbus.com/DEMO-$i',
          coverUrl: 'https://images.example.test/$i.jpg',
        ),
    ];
    final controller = MovieSearchController(
      SearchLanes((_, _, _) async => ContentPage(items, null)),
      'DEMO',
      MovieSearchType.censored,
      MovieRange.all,
      includeSupplement: false,
    );
    addTearDown(controller.dispose);
    if (search) controller.start();
    await mount(
      tester,
      search
          ? MovieSearchResults(search: controller)
          : CustomScrollView(slivers: [ItemGrid(items: items)]),
    );
    return tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
  }

  for (final host in [
    'images.example.test',
    'tp.mllsh.com',
    'c0.jdbstatic.com',
  ]) {
    testWidgets(
      'last cover listener cancels $host and a revisit starts cleanly',
      (tester) async {
        await setup(tester);
        final cover = CatalogImage(
          url: 'https://$host/cover.jpg',
          referer: _page,
        );
        await mount(tester, cover);
        final first = network.requests.single;
        expect(first.headers.values['cookie'], isNull);
        expect(
          first.headers.values['referer'],
          host == 'images.example.test' ? _page : 'https://javdb.com/',
        );
        await leave(tester);
        final stopped = first.aborted;
        await mount(tester, cover);
        await leave(tester);
        final aborted = await finish(tester);
        expect([stopped, network.requests.length, aborted], [true, 2, 2]);
      },
    );
  }

  testWidgets(
    'another visible cover shares the same bitmap across referring pages',
    (tester) async {
      await setup(tester);
      const second = SizedBox(
        key: ValueKey('second'),
        width: 120,
        height: 150,
        child: CatalogImage(url: _url, referer: '$_page?page=2'),
      );
      await mount(
        tester,
        const Row(
          children: [
            SizedBox(
              width: 120,
              height: 150,
              child: CatalogImage(url: _url, referer: _page),
            ),
            second,
          ],
        ),
      );
      await mount(tester, const Row(children: [second]));
      expect(network.requests.single.aborted, isFalse);
      expect(disk.reads, 1);
      await leave(tester);
      expect(await finish(tester), 1);
    },
  );

  for (final width in [120.0, 360.0]) {
    testWidgets(
      'the remaining cover renders after the first leaves at width $width',
      (tester) async {
        await setup(tester);
        final bytes = normalImage();
        final gate = Completer<Uint8List>();
        disk.gate = gate;
        final second = SizedBox(
          key: const ValueKey('second'),
          width: width,
          height: width * 1.25,
          child: const CatalogImage(url: _url, referer: '$_page?page=2'),
        );
        await mount(
          tester,
          Column(
            children: [
              const SizedBox(
                width: 120,
                height: 150,
                child: CatalogImage(url: _url, referer: _page),
              ),
              second,
            ],
          ),
        );
        await mount(tester, Column(children: [second]));
        gate.complete(bytes);
        await tester.pump();
        final image = tester.renderObject<RenderImage>(find.byType(RawImage));
        for (var i = 0; i < 50 && image.image == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(image.image, isNotNull);
        await leave(tester);
        expect(network.requests, isEmpty);
        expect(disk.reads, 1);
        expect(container.read(imageRetentionProvider).bytes, bytes.length);
      },
    );
  }

  testWidgets('leaving during a disk miss never starts the download', (
    tester,
  ) async {
    await setup(tester);
    disk.gate = Completer<Uint8List?>();
    await mount(tester, const CatalogImage(url: _url, referer: _page));
    expect(disk.reads, 1);
    await leave(tester);
    disk.gate!.complete(null);
    await tester.pumpAndSettle();
    await finish(tester);
    expect(network.requests, isEmpty);
  });

  testWidgets('late bytes of a removed card do not enter the encoded LRU', (
    tester,
  ) async {
    await setup(tester);
    final gate = Completer<Uint8List>();
    disk.gate = gate;
    await mount(tester, const CatalogImage(url: _url, referer: _page));
    final cache = container.read(imageRetentionProvider);
    await leave(tester);
    gate.complete(Uint8List(1024 * 1024));
    await tester.pumpAndSettle();
    expect(cache.bytes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'queued reads share both transports, skip cancellations and let disk hits through',
    (tester) async {
      await setup(tester);
      final load = container.read(catalogMediaLoaderProvider);
      final page = Uri.parse(_page);
      final tokens = List.generate(12, (_) => CancelToken());
      final results = [
        for (var i = 0; i < tokens.length; i++)
          expectLater(
            load(
              Uri.https(
                i.isEven ? 'images.example.test' : 'tp.mllsh.com',
                '/$i.jpg',
              ),
              page,
              tokens[i],
            ),
            throwsA(anything),
          ),
      ];
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final first = network.requests.length;
      tokens[8].cancel();
      final saved = normalImage();
      disk.gate = Completer<Uint8List>()..complete(saved);
      expect(await load(Uri.parse(_url), page, CancelToken()), same(saved));
      network.requests.first.finish();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final paths = network.requests.map((r) => r.uri.path).toList();
      for (final token in tokens) {
        if (!token.isCancelled) token.cancel();
      }
      await tester.pump(const Duration(milliseconds: 150));
      await Future.wait(results);
      await finish(tester);
      expect(first, 8);
      expect(paths, [for (var i = 0; i < 8; i++) '/$i.jpg', '/9.jpg']);
      expect(network.requests, hasLength(9));
      expect(network.peak, 8);
    },
  );

  testWidgets('priority slots are bounded and released without a disk cache', (
    tester,
  ) async {
    await setup(tester, withDisk: false);
    Widget covers({bool dismiss = false, bool remove = false}) => Row(
      children: [
        for (var i = 0; i < 12; i++)
          if (!remove || i != 8)
            SizedBox(
              key: ValueKey(i),
              width: 30,
              child: CatalogImage(
                url: 'https://images.example.test/$i.jpg',
                referer: _page,
                priority: i >= 8 && !(dismiss && i == 10),
              ),
            ),
      ],
    );

    await mount(tester, covers());
    final first = network.requests.length;
    // #10 loses priority but remains in the grid. Freeing a reserved
    // slot should now promote #11, even during the cancellation delay.
    await mount(tester, covers(dismiss: true));
    await mount(tester, covers(dismiss: true, remove: true));
    final paths = network.requests.map((r) => r.uri.path).toList();
    await leave(tester);
    final stopped = await finish(tester);
    expect(first, 10);
    expect(network.peak, 10);
    expect(paths, [for (var i = 0; i < 10; i++) '/$i.jpg', '/11.jpg']);
    expect(stopped, 11);
  });

  testWidgets(
    'opening a detail and a queued preview still works with a stalled grid',
    (tester) async {
      await setup(tester);
      await mountGrid(tester, false, 80);
      expect(network.requests, hasLength(8));
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const MovieDetail(
            item: CatalogItem(
              id: 'javbus:movie:DEMO-001',
              kind: ContentKind.movie,
              title: 'DEMO-001',
              subtitle: '',
              body: '',
              pageUrl: _page,
              coverUrl: _url,
              movieInfo: MovieInfo(
                images: [
                  MovieImage(
                    'https://images.example.test/thumb.jpg',
                    'https://images.example.test/full.jpg',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final afterDetail = network.requests
          .skip(8)
          .map((r) => r.uri.path)
          .toList();
      await tester.tap(find.bySemanticsLabel('查看预览图 1'));
      await tester.pumpAndSettle();
      final afterTap = network.requests.skip(8).map((r) => r.uri.path).toList();
      navigator.pop();
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();
      await leave(tester);
      final stopped = await finish(tester);
      expect(afterDetail, ['/cover.jpg']);
      expect(afterTap, ['/cover.jpg', '/full.jpg']);
      expect(stopped, 10);
      expect(disk.reads, 10);
    },
  );

  for (final search in [false, true]) {
    for (final reverse in [true, false]) {
      testWidgets(
        'rapid jumps bound cold GETs, search=$search reverse=$reverse',
        (tester) async {
          await setup(tester);
          final position = await mountGrid(tester, search, reverse ? 80 : 800);
          final initial = network.requests.length;
          final cache = PaintingBinding.instance.imageCache;
          final active = network.requests.where((r) => !r.aborted);

          var pending = cache.pendingImageCount;
          for (var i = 1; i <= 31; i++) {
            position.jumpTo(
              reverse ? (i.isOdd ? position.maxScrollExtent : 0) : i * 2000.0,
            );
            for (var frame = 0; frame < 3; frame++) {
              await tester.pump(const Duration(milliseconds: 16));

              if (cache.pendingImageCount > pending) {
                pending = cache.pendingImageCount;
              }
            }
          }
          await tester.pump(const Duration(milliseconds: 150));
          final mounted = tester
              .widgetList<CatalogImage>(
                find.byType(CatalogImage, skipOffstage: false),
              )
              .map((widget) => widget.url)
              .toSet();
          final stillLoading = active.map((r) => r.uri.toString()).toSet();
          final total = network.requests.length;
          final unique = network.requests.map((r) => r.uri).toSet().length;
          await leave(tester);
          final stopped = await finish(tester);
          expect(initial, 8);
          expect(network.peak, lessThanOrEqualTo(8));
          expect(pending, lessThanOrEqualTo(12));
          expect(total, lessThanOrEqualTo(24));
          expect(unique, total);
          expect(stillLoading, hasLength(8));
          expect(mounted, containsAll(stillLoading));
          expect(stopped, total);
          expect(cache.pendingImageCount, 0);
        },
      );
    }

    testWidgets(
      'recycled covers stop while the new rows stay active, search=$search',
      (tester) async {
        await setup(tester);
        final position = await mountGrid(tester, search, 80);
        final initial = network.requests.toList();
        expect(initial, isNotEmpty);
        position.jumpTo(position.maxScrollExtent);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
        final mounted = tester
            .widgetList<CatalogImage>(
              find.byType(CatalogImage, skipOffstage: false),
            )
            .map((widget) => widget.url)
            .toSet();
        final active = network.requests
            .where((r) => mounted.contains(r.uri.toString()))
            .toList();
        final stopped = initial.where((r) => r.aborted).length;
        expect(mounted, isNotEmpty);
        expect(active, hasLength(mounted.length));
        expect(active.every((r) => !r.aborted), isTrue);
        await leave(tester);
        final aborted = await finish(tester);
        expect(stopped, initial.length);
        expect(aborted, network.requests.length);
      },
    );
  }

  testWidgets(
    'leaving movie detail cancels cover size lookup, portraits and full previews',
    (tester) async {
      await setup(tester);
      await mount(
        tester,
        const MovieDetail(
          item: CatalogItem(
            id: 'javbus:movie:DEMO-001',
            kind: ContentKind.movie,
            title: 'DEMO-001',
            subtitle: '',
            body: '',
            pageUrl: _page,
            coverUrl: _url,
            movieInfo: MovieInfo(
              actresses: [
                CatalogItem(
                  id: 'javbus:actress:example',
                  kind: ContentKind.actress,
                  title: '虚构演员',
                  subtitle: '',
                  body: '',
                  coverUrl: 'https://images.example.test/actor.jpg',
                ),
              ],
              images: [
                MovieImage(
                  'https://images.example.test/thumb.jpg',
                  'https://images.example.test/full.jpg',
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        network.requests.map((r) => r.uri.path),
        unorderedEquals(['/cover.jpg', '/actor.jpg', '/full.jpg']),
      );
      await leave(tester);
      expect(await finish(tester), 3);
    },
  );
}
