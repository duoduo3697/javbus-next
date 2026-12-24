import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/features/local_media/local_media_matcher.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'support.dart';
import 'auth_test.dart' show MemorySession;

import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

extension TestMediaBindings on LocalMediaRepository {
  List<LocalVideo> forMovie(String owner, String movie) =>
      videos.where((v) => v.bindings[owner] == movie).toList();
}

class ExistingSessionFixture extends AuthRepository {
  ExistingSessionFixture() : super(store: MemorySession());
  int verifications = 0;
  @override
  Future<void> verify() async {
    verifications++;
  }

  void confirm(bool value) {
    verified = value;
    notifyListeners();
  }
}

class MediaPlatformFixture extends LocalMediaPlatform {
  List<LocalVideo> files = [];
  bool fail = false;
  final forgotten = <String>[];
  @override
  Future<List<LocalVideo>> scan(MediaDirectory directory) async {
    if (fail) throw StateError('目录离线');
    return files;
  }

  @override
  Future<void> forget(MediaDirectory directory) async {
    forgotten.add(directory.token);
  }
}

class MatchingCatalog extends TestCatalogRepository {
  bool fail = false;
  ContentPage page = const ContentPage([], null);
  Completer<ContentPage>? pending;
  int requests = 0;
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    requests++;
    if (pageUrl == null) {
      expect(page, 0, reason: 'catalog first pages start at 0');
    }
    if (fail) throw const CatalogFailure('查询失败');
    expect(query.movieRange, MovieRange.all);
    return pending?.future ?? this.page;
  }
}

const root = MediaDirectory('tree:films', '影片');
const video = LocalVideo(
  directory: 'tree:films',
  file: 'one',
  name: 'DEMO-123-CD1.mp4',
  parent: 'DEMO-123',
  bytes: 42,
);
const other = LocalVideo(
  directory: 'tree:films',
  file: 'two',
  name: 'DEMO-123-CD2.MKV',
  parent: 'DEMO-123',
  bytes: 43,
);
const movie = CatalogItem(
  id: 'javbus:movie:DEMO-123',
  kind: ContentKind.movie,
  title: '虚构影片',
  subtitle: 'DEMO-123',
  body: '',
);

class _CountingStore extends MemoryStore {
  int writes = 0, characters = 0;
  @override
  Future<void> writeRecord(String key, String? data) {
    if (key == 'local-media/index-v1' && data != null) {
      writes++;
      characters += data.length;
    }
    return super.writeRecord(key, data);
  }
}

void main() {
  test(
    'fast scans checkpoint large repeated matches in bounded batches',
    () async {
      final store = _CountingStore();
      final platform = MediaPlatformFixture()
        ..files = [
          for (var i = 0; i < 1024; i++)
            LocalVideo(
              directory: video.directory,
              file: 'file$i',
              name: video.name,
              parent: video.parent,
              bytes: video.bytes,
            ),
        ];
      final media = LocalMediaRepository(store, platform);
      await media.add(root);
      await media.scan(root);
      store.writes = store.characters = 0;
      final catalog = MatchingCatalog()
        ..page = const ContentPage([movie], null);
      await matchLocalVideos(
        media: media,
        catalog: catalog,
        owner: 'javbus:user:one',
        isCurrent: () => true,
      );
      expect(catalog.requests, 1);
      expect(media.forMovie('javbus:user:one', movie.id), hasLength(1024));
      expect(store.characters, lessThan(1800000));
      expect(store.writes, lessThanOrEqualTo(8));
    },
  );
  test('removing missing records preserves available files, roots and unrelated data', () async {
    final store = MemoryStore();
    final platform = MediaPlatformFixture()..files = [video, other];
    final media = LocalMediaRepository(store, platform);
    await media.add(root);
    await media.scan(root);
    await media.bind(video.id, 'javbus:user:one', movie.id);
    platform.files = [other];
    await media.scan(root);
    await media.removeMissing({video.id, other.id});
    expect(media.videos.map((v) => v.id), [other.id]);
    expect(media.directories, [root]);
    expect(platform.forgotten, isEmpty);
    final reloaded = LocalMediaRepository(store, platform);
    await reloaded.load();
    expect(reloaded.videos.map((v) => v.id), [other.id]);
    platform.files = [video, other];
    await media.scan(root);
    expect(media.videos, hasLength(2));
  });

  test('local media observes a cached account without starting guest login verification', () {
    final auth = ExistingSessionFixture()
      ..user = const SiteUser(uid: '101', name: '虚构用户');
    final container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(auth)],
    );
    addTearDown(container.dispose);
    addTearDown(auth.dispose);
    expect(container.read(localMediaOwnerProvider), isNull);
    expect(auth.verifications, 0);
    auth.confirm(true);
    expect(container.read(localMediaOwnerProvider), 'javbus:user:101');
    auth.confirm(false);
    expect(container.read(localMediaOwnerProvider), isNull);
    expect(auth.verifications, 0);
  });

  test('video suffixes and the existing code recognizer handle file and parent candidates', () {
    for (final ext in videoExtensions) {
      expect(isLocalVideo('file.${ext.toUpperCase()}'), isTrue);
    }
    for (final name in [
      'file.mp4.part',
      'file.tmp',
      'film.torrent',
      'mp4',
      'cover.jpg',
    ]) {
      expect(isLocalVideo(name), isFalse);
    }
    expect(localMovieCodes('demo_123_CD1.MP4', ''), {'DEMO-123'});
    expect(localMovieCodes('CD1.mp4', 'DEMO-123'), {'DEMO-123'});
    expect(localMovieCodes('DEMO-123.mp4', 'TEST-456'), {
      'DEMO-123',
      'TEST-456',
    });
    expect(localMovieCodes('1080p.HEVC-265.MP4', ''), isEmpty);
    expect(localMovieCodes('FC2-PPV-1234567.mp4', ''), {'FC2-PPV-1234567'});
  });
  test(
    'rescan retains bindings, missing files, progress and unrelated data',
    () async {
      final store = MemoryStore();
      final platform = MediaPlatformFixture()..files = [video, other];
      final repo = LocalMediaRepository(store, platform);
      await repo.add(root);
      await repo.scan(root);
      await repo.bind(video.id, 'javbus:user:one', movie.id);
      await repo.bind(video.id, 'javbus:user:two', 'javbus:movie:TEST-456');
      await repo.savePosition(video, const Duration(seconds: 53));
      store.values['cinema/favorite'] = 'keep';
      store.drafts['draft'] = 'keep';
      platform.files = [video];
      await repo.scan(root);
      expect(
        repo.videos.singleWhere((v) => v.file == 'two').available,
        isFalse,
      );
      expect(repo.forMovie('javbus:user:one', movie.id).single.file, 'one');
      expect(repo.forMovie('javbus:guest', movie.id), isEmpty);
      await repo.bind(video.id, 'javbus:user:one', null);
      expect(
        repo.forMovie('javbus:user:two', 'javbus:movie:TEST-456'),
        hasLength(1),
      );
      final restored = LocalMediaRepository(store, platform);
      await restored.load();
      expect(restored.directories.single.token, root.token);
      expect(await restored.position(video), const Duration(seconds: 53));
      await repo.remove(root);
      expect(platform.forgotten, [root.token]);
      expect(repo.videos, isEmpty);
      expect(store.values['cinema/favorite'], 'keep');
      expect(store.drafts['draft'], 'keep');
    },
  );
  test(
    'failed scan or storage write never erases a previous successful index',
    () async {
      final store = MemoryStore();
      final platform = MediaPlatformFixture()..files = [video];
      final repo = LocalMediaRepository(store, platform);
      await repo.add(root);
      await repo.scan(root);
      platform.fail = true;
      await expectLater(repo.scan(root), throwsStateError);
      expect(repo.videos.single.available, isTrue);
      platform.fail = false;
      platform.files = [];
      store.failWrites = true;
      await expectLater(repo.scan(root), throwsStateError);
      await expectLater(repo.remove(root), throwsStateError);
      expect(repo.videos.single.available, isTrue);
      expect(platform.forgotten, isEmpty);
      store.failWrites = false;
      await repo.scan(root);
      expect(repo.videos.single.available, isFalse);
    },
  );
  test('automatic matching requires exact, unique, complete results and reuses a code lookup', () async {
    final platform = MediaPlatformFixture()..files = [video, other];
    final repo = LocalMediaRepository(MemoryStore(), platform);
    await repo.add(root);
    await repo.scan(root);
    final catalog = MatchingCatalog()..page = const ContentPage([movie], 2);
    Future<void> match() => matchLocalVideos(
      media: repo,
      catalog: catalog,
      owner: 'javbus:user:one',
      isCurrent: () => true,
    );
    await match();
    expect(repo.forMovie('javbus:user:one', movie.id), isEmpty);
    expect(catalog.requests, 1);
    catalog.page = const ContentPage([
      CatalogItem(
        id: 'javbus:movie:TEST-456',
        kind: ContentKind.movie,
        title: '虚构',
        subtitle: 'TEST-456',
        body: '',
      ),
    ], null);
    await match();
    expect(repo.forMovie('javbus:user:one', movie.id), isEmpty);
    catalog.page = const ContentPage([movie], null);
    await match();
    expect(repo.forMovie('javbus:user:one', movie.id), hasLength(2));
    await match();
    expect(catalog.requests, 3);
  });
  test(
    'account change discards an in-flight lookup without persisting a binding',
    () async {
      final platform = MediaPlatformFixture()..files = [video];
      final repo = LocalMediaRepository(MemoryStore(), platform);
      await repo.add(root);
      await repo.scan(root);
      final catalog = MatchingCatalog()..pending = Completer<ContentPage>();
      var current = true;
      final matching = matchLocalVideos(
        media: repo,
        catalog: catalog,
        owner: 'javbus:user:one',
        isCurrent: () => current,
      );
      current = false;
      catalog.pending!.complete(const ContentPage([movie], null));
      await matching;
      expect(repo.videos.single.bindings, isEmpty);
      await repo.bind(
        video.id,
        'javbus:user:one',
        movie.id,
        isCurrent: () => false,
      );
      expect(repo.videos.single.bindings, isEmpty);
    },
  );
}
