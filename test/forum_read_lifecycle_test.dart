import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/forum_thread_controller.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/profile/site_daily_check.dart';
import 'package:jnext/shared/data/catalog.dart' show CatalogFailure;
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_test.dart' show FakeSite, MemorySession, authenticated;
import 'forum_image_status_test.dart' show normalImage;
import 'saved_images_test.dart' show ImagePlatform;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'javbus_test.dart' show FixtureAdapter, client;
import 'support.dart' show MemoryStore;

const _id = 'javbus:post:101';
const _image = 'https://images.example.test/original.png';
const _referer = '$javbusOrigin/forum/forum.php?mod=viewthread&tid=101';

class _Gate extends FixtureAdapter {
  _Gate(super.respond);
  final blocked = <String>{};
  final started = Completer<void>(), release = Completer<void>();
  final requests = <String>[], cancelled = <String>[];
  final imagePaths = <String>[];
  final replies = <String, Completer<ResponseBody>>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final p = uri.queryParameters;
    final name = uri.host == 'images.example.test'
        ? 'image'
        : p['ac'] ?? p['action'] ?? p['mod'];
    if (blocked.contains(name)) {
      requests.add(name!);
      if (name == 'image') imagePaths.add(uri.path);
      if (!started.isCompleted) started.complete();
      cancelFuture?.then((_) => cancelled.add(name));
      if (replies[uri.path] case final reply?) return reply.future;
      await release.future;
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

class _Site extends FakeSite {
  late final gate = _Gate(respond);
  final forum = ForumFixtureSite();

  @override
  JavbusClient transport() {
    if (adapters.isNotEmpty) return super.transport();
    adapters.add(gate);
    return client(gate);
  }

  @override
  ResponseBody respond(RequestOptions r) {
    if (r.uri.host == 'images.example.test') {
      return ResponseBody.fromBytes(
        [1, 2, 3],
        200,
        headers: {
          'content-type': ['image/png'],
        },
      );
    }
    if (r.uri.path == '/forum/forum.php' &&
        r.uri.queryParameters['mod'] != null) {
      return forum.respond(r);
    }
    return super.respond(r);
  }
}

class _Saved extends SavedImagesRepository {
  _Saved() : super(MemoryStore(), () async => throw UnimplementedError());
  final copies = <String, Uint8List>{};
  final lookedUp = <String>{};
  final started = Completer<void>(), release = Completer<void>();

  @override
  Future<Uint8List?> bytesForUrl(String owner, String url) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    lookedUp.add(url);
    return copies[url];
  }
}

class _Daily extends SiteDailyCheck {
  @override
  String? build() => null;
}

void main() {
  late _Site site;
  late _Gate gate;
  setUp(() {
    site = _Site();
    gate = site.gate;
    addTearDown(() {
      if (!gate.release.isCompleted) gate.release.complete();
    });
  });

  group('account image reads', () {
    late ProviderContainer container;
    late DiskCache cache;
    late _Saved saved;
    late String owner;
    setUp(() async {
      final auth = await authenticated(site, MemorySession());
      addTearDown(auth.dispose);
      owner = auth.user!.owner;
      final root = await Directory.systemTemp.createTemp('forum-images-');
      addTearDown(() async => root.delete(recursive: true));
      cache = DiskCache(() async => root);
      saved = _Saved();
      container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          diskCacheProvider.overrideWithValue(cache),
          savedImagesRepositoryProvider.overrideWithValue(saved),
        ],
      );
      addTearDown(() async {
        container.dispose();
        if (!saved.release.isCompleted) saved.release.complete();
        await cache.size();
      });
    });

    ProviderSubscription<AsyncValue<Uint8List>> listen(String referer) =>
        container.listen(
          forumImageProvider((owner: owner, url: _image, referer: referer)),
          (_, _) {},
        );
    test(
      'cache hits bypass the queue and expired requests stay off the network',
      () async {
        gate.blocked.add('image');
        saved.release.complete();
        final load = container.read(forumMediaLoaderProvider);
        Future<Uint8List> read(String path) => load(
          Uri.https('images.example.test', '/$path.png'),
          Uri.parse(_referer),
          CancelToken(),
        );
        const local = 'https://images.example.test/saved.png';
        const disk = 'https://images.example.test/disk.png';
        await cache.write(
          privateImageKey(owner, disk),
          Uint8List.fromList([4]),
        );
        saved.copies[local] = Uint8List.fromList([5]);
        final pending = [
          for (var i = 0; i < 10; i++)
            expectLater(read('$i'), throwsA(isA<CatalogFailure>())),
        ];
        for (
          var i = 0;
          i < 200 && (saved.lookedUp.length < 10 || gate.imagePaths.length < 6);
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(saved.lookedUp, hasLength(10));
        final first = [...gate.imagePaths];
        expect(await read('disk').timeout(const Duration(seconds: 2)), [4]);
        expect(await read('saved').timeout(const Duration(seconds: 2)), [5]);
        expect(saved.lookedUp, isNot(contains(disk)));
        await container.read(authRepositoryProvider)!.expire();
        gate.release.complete();
        await Future.wait(pending);
        expect(first, hasLength(6));
        expect(gate.imagePaths, first);
        for (var i = 0; i < 10; i++) {
          expect(
            await cache.read(
              privateImageKey(owner, 'https://images.example.test/$i.png'),
            ),
            isNull,
          );
        }
      },
    );

    test(
      'leaving during saved copy lookup skips the network and disk write',
      () async {
        final sub = listen(_referer);
        await saved.started.future;
        final done = container
            .read(
              forumImageProvider((owner: owner, url: _image, referer: _referer))
                  .future,
            )
            .then<void>((_) {}, onError: (Object _) {});
        sub.close();
        await container.pump();
        saved.release.complete();
        await done;
        expect(gate.calls.where((r) => r.uri.toString() == _image), isEmpty);
        expect(await cache.read(privateImageKey(owner, _image)), isNull);
      },
    );

    test('reattaching before disposal keeps the same download', () async {
      gate.blocked.add('image');
      saved.release.complete();
      final first = listen(_referer);
      await gate.started.future;
      first.close();
      final again = listen(_referer);
      await container.pump();
      gate.release.complete();
      expect(
        await container.read(
          forumImageProvider((owner: owner, url: _image, referer: _referer))
              .future,
        ),
        [1, 2, 3],
      );
      expect(gate.cancelled, isEmpty);
      expect(gate.requests, ['image']);
      again.close();
    });

    test('a second referring page keeps one shared download alive', () async {
      gate.blocked.add('image');
      saved.release.complete();
      final first = listen(_referer);
      await gate.started.future;
      const other = '$_referer&page=2';
      final second = listen(other);
      first.close();
      await container.pump();
      expect(gate.cancelled, isEmpty);
      gate.release.complete();
      expect(
        await container.read(
          forumImageProvider((owner: owner, url: _image, referer: other))
              .future,
        ),
        [1, 2, 3],
      );
      expect(gate.requests, ['image']);
      expect(await cache.read(privateImageKey(owner, _image)), [1, 2, 3]);
      second.close();
    });

    test(
      'last reader aborts and a quick revisit starts a fresh download',
      () async {
        gate.blocked.add('image');
        saved.release.complete();
        final first = listen(_referer);
        await gate.started.future;
        final second = listen('$_referer&page=2');
        first.close();
        await container.pump();
        expect(gate.cancelled, isEmpty);
        second.close();
        await container.pump();
        await Future<void>.delayed(Duration.zero);
        final cancelled = gate.cancelled.length;
        final again = listen(_referer);
        gate.release.complete();
        expect(
          await container.read(
            forumImageProvider((owner: owner, url: _image, referer: _referer))
                .future,
          ),
          [1, 2, 3],
        );
        expect([cancelled, gate.requests.length], [1, 2]);
        again.close();
      },
    );
  });

  group('thread controller', () {
    late JavbusForumRepository repo;
    late ForumThreadController reader;
    setUp(() {
      final transport = site.transport();
      addTearDown(transport.close);
      repo = JavbusForumRepository(transport);
      reader = ForumThreadController(repo, _id);
    });

    for (final name in ['viewthread', 'commentmore']) {
      test('leaving cancels active $name pagination', () async {
        await reader.refresh();
        gate.blocked.add(name);
        final result = name == 'viewthread'
            ? reader.more()
            : reader.moreComments('201');
        await gate.started.future;
        reader.dispose();
        await Future<void>.delayed(Duration.zero);
        gate.release.complete();
        await result;
        expect(gate.cancelled, [name]);
        expect(reader.floors, hasLength(1));
      });
    }

    test(
      'refresh releases stale paging and restores the retained comment button',
      () async {
        await reader.refresh();
        await reader.more();
        gate.blocked.add('commentmore');
        final pending = reader.moreComments('201');
        await gate.started.future;
        await reader.refreshPage(reader.floors.last.pageUri!);
        gate.release.complete();
        await pending;
        expect(gate.cancelled, ['commentmore']);
        expect(reader.comments['201']!.loading, isFalse);
        await reader.moreComments('201');
        expect(reader.comments['201']!.visible, 7);
        reader.dispose();
      },
    );
    test('manual readback sharing a thread survives page disposal', () async {
      gate.blocked.add('viewthread');
      final first = reader.refresh();
      await gate.started.future;
      final readback = repo.thread(_id);
      await Future<void>.delayed(Duration.zero);
      reader.dispose();
      await Future<void>.delayed(Duration.zero);
      gate.release.complete();
      await first;
      expect((await readback).floors.single.id, '201');
      expect(gate.cancelled, isEmpty);
      expect(gate.requests, ['viewthread']);
    });
    test('another reader still receives a shared thread', () async {
      gate.blocked.add('viewthread');
      final first = reader.refresh();
      await gate.started.future;
      final other = ForumThreadController(repo, _id);
      addTearDown(other.dispose);
      final second = other.refresh();
      await Future<void>.delayed(Duration.zero);
      reader.dispose();
      await Future<void>.delayed(Duration.zero);
      gate.release.complete();
      await Future.wait([first, second]);
      expect(gate.cancelled, isEmpty);
      expect(gate.requests, ['viewthread']);
      expect(other.floors.single.id, '201');
      expect(reader.floors, isEmpty);
    });
  });

  Future<void> open(
    WidgetTester tester,
    List<String> blocked, {
    String? markup,
    ImagePlatform? platform,
  }) async {
    final login = authenticated(site, MemorySession());
    await tester.pump(const Duration(milliseconds: 10));
    final auth = await login
      ..loginRevision = null;
    addTearDown(auth.dispose);
    site.forum.threadMarkup = markup ?? threadFixture(next: false);
    gate.blocked.addAll(blocked);
    final store = MemoryStore();
    final repo = JavbusForumRepository(auth.client, auth: auth);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (platform != null)
            platformActionsProvider.overrideWithValue(platform),
          preferencesProvider.overrideWithValue(prefs),
          authRepositoryProvider.overrideWithValue(auth),
          localStoreProvider.overrideWithValue(store),
          forumReadRepositoryProvider.overrideWithValue(repo),
          catalogProvider.overrideWithValue(
            JavbusCatalogRepository(store, client: auth.client, forum: repo),
          ),
          siteDailyCheckProvider.overrideWith(_Daily.new),
        ],
        child: const JNextApp(initialLocation: '/favorites'),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/post/$_id');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(RemotePostReader), findsOneWidget);
  }

  for (final save in [false, true]) {
    testWidgets(
      'long post bounds downloads and prioritizes an opened original, save=$save',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(600, 1200);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final images = List.generate(
          60,
          (i) =>
              '<img src="https://images.example.test/$i.png" width="120" height="72">',
        ).join();
        final platform = ImagePlatform();
        final selected = Completer<ResponseBody>();
        if (save) gate.replies['/7.png'] = selected;
        await open(
          tester,
          ['image'],
          platform: platform,
          markup: threadFixture(next: false)
              .replaceFirst('<p>虚构首楼正文 <b>重点内容</b></p>', images),
        );
        await tester.pump(const Duration(milliseconds: 100));
        final first = [...gate.imagePaths];
        final mounted = find
            .byType(ForumImageView, skipOffstage: false)
            .evaluate()
            .length;
        final queued = find.byWidgetPredicate(
          (w) => w is ForumImageView && w.image.url.endsWith('/7.png'),
        );
        await tester.tapAt(tester.getTopLeft(queued) + const Offset(60, 36));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 30));
        expect(find.byType(ForumImageGallery), findsOneWidget);
        final withViewer = [...gate.imagePaths];
        if (save) {
          await tester.tap(find.byTooltip('图片操作'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          await tester.tap(find.text('保存到相册'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(platform.saved, isNull);
          final bytes = normalImage();
          selected.complete(
            ResponseBody.fromBytes(
              bytes,
              200,
              headers: {
                'content-type': ['image/png'],
              },
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(platform.saved, bytes);
          expect(gate.release.isCompleted, isFalse);
        }
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));
        final stopped = gate.cancelled.length;
        gate.release.complete();
        await tester.pumpAndSettle();
        expect(mounted, greaterThan(8));
        expect(first, [for (var i = 0; i < 6; i++) '/$i.png']);
        expect(withViewer, [...first, '/7.png']);
        expect(stopped, save ? 6 : 7);
        expect(gate.imagePaths, withViewer);
      },
    );
  }

  testWidgets(
    'a response during the exit animation cannot start additional reads',
    (tester) async {
      await open(tester, ['viewthread', 'image', 'favorite']);
      expect(gate.requests, ['viewthread']);
      await tester.binding.handlePopRoute();
      await tester.pump();
      gate.release.complete();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(gate.requests, ['viewthread']);
      expect(gate.cancelled, ['viewthread']);
    },
  );

  testWidgets(
    'closing the reader releases the body image and automatic favorite check',
    (tester) async {
      await open(tester, ['image', 'favorite']);
      expect(gate.requests, unorderedEquals(['image', 'favorite']));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(RemotePostReader), findsNothing);
      final cancelled = [...gate.cancelled];
      gate.release.complete();
      await tester.pumpAndSettle();
      expect(cancelled, unorderedEquals(['image', 'favorite']));
    },
  );
}
