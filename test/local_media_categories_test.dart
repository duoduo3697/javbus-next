import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/local_media/local_media_matcher.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'local_media_test.dart'
    show TestMediaBindings, MediaPlatformFixture, root, video, other, movie;
import 'support.dart';
import 'unified_search_test.dart' show film, SearchLanes;

const owner = 'javbus:user:one';
const dbOwner = 'javdb:user:one';
LocalVideo file(String name, String id) => LocalVideo(
  directory: root.token,
  file: id,
  name: name,
  parent: '',
  bytes: 40,
);
Future<LocalMediaRepository> indexed(
  List<LocalVideo> files, [
  MemoryStore? store,
]) async {
  final media = LocalMediaRepository(
    store ?? MemoryStore(),
    MediaPlatformFixture()..files = files,
  );
  await media.add(root);
  await media.scan(root);
  return media;
}

Future<void> match(
  LocalMediaRepository media,
  CatalogRepository catalog, {
  String account = owner,
  bool Function()? current,
}) => matchLocalVideos(
  media: media,
  catalog: catalog,
  owner: account,
  includeSupplement: true,
  isCurrent: current ?? () => true,
);

class BoundSummaryCatalog extends TestCatalogRepository {
  BoundSummaryCatalog(this.item);
  final CatalogItem item;
  int requests = 0;
  @override
  Future<CatalogItem?> load(String id) async {
    requests++;
    expect(id, item.id);
    return item;
  }
}

class _CountingStore extends MemoryStore {
  int writes = 0;
  @override
  Future<void> writeRecord(String key, String? data) {
    if (key == 'local-media/index-v1') writes++;
    return super.writeRecord(key, data);
  }
}

void main() {
  test('matching many segments batches durable index writes', () async {
    final store = _CountingStore();
    final media = await indexed([
      for (var i = 0; i < 200; i++) file('DEMO-123.mp4', 'file$i'),
    ], store);
    store.writes = 0;
    final catalog = SearchLanes(
      (q, p, u) async => q.filter == null
          ? const ContentPage([movie], null)
          : const ContentPage([], null),
    );
    await match(media, catalog);
    expect(catalog.calls, hasLength(3));
    expect(store.writes, lessThanOrEqualTo(5));
    final reloaded = LocalMediaRepository(store, media.platform);
    await reloaded.load();
    expect(reloaded.forMovie(owner, movie.id), hasLength(200));
    expect(reloaded.matches[owner]!.keys, [movie.id]);
  });

  test(
    'manual corrections and removed files win over pending matches',
    () async {
      final media = await indexed([video, other]);
      final result = Completer<ContentPage>();
      final catalog = SearchLanes(
        (q, p, u) async => q.filter == null
            ? await result.future
            : const ContentPage([], null),
      );
      final pending = match(media, catalog);
      await media.bind(video.id, owner, 'javbus:movie:TEST-222');
      result.complete(const ContentPage([movie], null));
      await pending;
      expect(media.videos.first.bindings[owner], 'javbus:movie:TEST-222');
      expect(media.videos.last.bindings[owner], movie.id);
      final stale = media.videos.last;
      await media.remove(root);
      await media.applyMatches(owner, {stale: movie}, isCurrent: () => true);
      expect(media.videos, isEmpty);
      expect(media.matches, isEmpty);
    },
  );

  test('a later failed lookup still saves earlier complete matches', () async {
    final media = await indexed([video, file('TEST-456.mp4', 'two')]);
    final catalog = SearchLanes((q, p, u) async {
      if (q.keyword == 'TEST-456') throw const CatalogFailure('offline');
      return q.filter == null
          ? const ContentPage([movie], null)
          : const ContentPage([], null);
    });
    await expectLater(match(media, catalog), throwsA(isA<CatalogFailure>()));
    expect(media.videos.first.bindings[owner], movie.id);
    expect(media.videos.last.bindings, isEmpty);
  });

  test('anime alphabetic codes are local-only candidates; metadata determines category', () {
    expect(localMovieCodes('QNB_M174.mp4', ''), {'QNB-M174'});
    expect(localMovieCodes('1080p.HEVC-H265.mp4', ''), isEmpty);
    expect(localMovieSource(movie), MovieSource.regular);
    expect(
      localMovieSource(film('javdb:movie:a', 'QNB-M174', MovieSource.anime)),
      MovieSource.anime,
    );
    expect(
      localMovieSource(
        const CatalogItem(
          id: 'javdb:movie:a',
          kind: ContentKind.movie,
          title: '',
          subtitle: '',
          body: '',
        ),
      ),
      isNull,
    );
  });
  test('minimal per-owner profiles survive relaunch, scan and browsing-cache removal', () async {
    final store = MemoryStore();
    final media = await indexed([video, other], store);
    final fc = film('javdb:movie:fc', 'FC2-123456', MovieSource.fc2);
    await media.bind(video.id, owner, fc.id, summary: fc);
    await media.bind(other.id, owner, fc.id, summary: fc);
    await media.bind(video.id, dbOwner, fc.id, summary: fc);
    store.values['catalog-summary/unused'] = 'remove';
    store.values.removeWhere((key, _) => key.startsWith('catalog-summary/'));
    final restored = LocalMediaRepository(store, media.platform);
    await restored.load();
    expect(restored.matches[owner]![fc.id]!.movieSource, MovieSource.fc2);
    expect(restored.forMovie(owner, fc.id), hasLength(2));
    await restored.scan(root);
    await restored.bind(video.id, owner, null);
    expect(restored.matches[owner]![fc.id], isNotNull);
    await restored.bind(other.id, owner, null);
    expect(restored.matches[owner], isNull);
    expect(restored.matches[dbOwner]![fc.id], isNotNull);
    await expectLater(
      restored.bind(video.id, dbOwner, movie.id),
      throwsArgumentError,
    );
    expect(restored.forMovie(dbOwner, fc.id), hasLength(1));
    store.failWrites = true;
    await expectLater(restored.bind(video.id, dbOwner, null), throwsStateError);
    expect(restored.matches[dbOwner]![fc.id], isNotNull);
    expect(restored.forMovie(dbOwner, fc.id), hasLength(1));
  });
  test(
    'old bindings and malformed optional metadata remain readable',
    () async {
      final store = MemoryStore();
      final media = await indexed([video], store);
      await media.bind(video.id, owner, movie.id);
      final data = jsonDecode(store.values['local-media/index-v1']!) as Map;
      data['matches'] = 'invalid optional field';
      store.values['local-media/index-v1'] = jsonEncode(data);
      final restored = LocalMediaRepository(store, media.platform);
      await restored.load();
      expect(restored.forMovie(owner, movie.id), hasLength(1));
      expect(restored.matches, isEmpty);
    },
  );
  test('three search lanes deduplicate same film, prefer Bus and reuse across segments', () async {
    final media = await indexed([video, other]);
    final repo = SearchLanes(
      (q, p, u) async => q.filter == null
          ? const ContentPage([movie], null)
          : q.filter!.endsWith(':0')
          ? ContentPage([film('javdb:movie:a', 'DEMO-123')], null)
          : const ContentPage([], null),
    );
    await match(media, repo);
    expect(repo.calls, hasLength(3));
    expect(media.forMovie(owner, movie.id), hasLength(2));
    expect(media.matches[owner]![movie.id]!.movieSource, MovieSource.regular);
  });
  test(
    'FC2 exact matching uses only one lane and persists the returned category',
    () async {
      final fcFile = file('FC2-PPV-1234567.mp4', 'fc');
      final media = await indexed([fcFile]);
      final fc = film('javdb:movie:fc', 'FC2-1234567', MovieSource.fc2);
      final repo = SearchLanes((q, p, u) async => ContentPage([fc], null));
      await match(media, repo);
      expect(repo.calls.single.$1.filter, 'javdb:search:3');
      expect(media.forMovie(owner, fc.id), hasLength(1));
      expect(media.matches[owner]![fc.id]!.movieSource, MovieSource.fc2);
    },
  );
  test(
    'DB-only owner searches DB lanes without exposing Bus matches',
    () async {
      final media = await indexed([video]);
      final db = film('javdb:movie:a', 'DEMO-123');
      final repo = SearchLanes(
        (q, p, u) async => q.filter!.endsWith(':0')
            ? ContentPage([db], null)
            : const ContentPage([], null),
      );
      await match(media, repo, account: dbOwner);
      expect(repo.calls, hasLength(2));
      expect(repo.calls.every((c) => c.$1.filter != null), isTrue);
      expect(media.forMovie(dbOwner, db.id), hasLength(1));
      expect(media.forMovie(owner, db.id), isEmpty);
    },
  );
  for (final mode in [
    'error',
    'pagination',
    'url',
    'same-source-duplicate',
    'category-conflict',
  ]) {
    test('automatic matching retains unbound files on $mode', () async {
      final media = await indexed([video]);
      final repo = SearchLanes((q, p, u) async {
        if (q.filter == null) return const ContentPage([movie], null);
        if (!q.filter!.endsWith(':0')) return const ContentPage([], null);
        if (mode == 'error') throw const CatalogFailure('failure');
        return ContentPage(
          [
            film(
              'javdb:movie:a',
              'DEMO-123',
              mode == 'category-conflict'
                  ? MovieSource.anime
                  : MovieSource.regular,
            ),
            if (mode == 'same-source-duplicate')
              film('javdb:movie:b', 'DEMO-123'),
          ],
          mode == 'pagination' ? 1 : null,
          nextUrl: mode == 'url' ? Uri.parse('https://example.org/next') : null,
        );
      });
      if (mode == 'error') {
        await expectLater(match(media, repo), throwsA(isA<CatalogFailure>()));
      } else {
        await match(media, repo);
      }
      if (mode == 'category-conflict') {
        expect(media.videos.single.bindings[owner], movie.id);
      } else {
        expect(media.videos.single.bindings, isEmpty);
      }
    });
  }
  test('explicit scan restores metadata by original binding ID without rematching filenames', () async {
    final media = await indexed([video, other]);
    const id = 'javdb:movie:existing';
    for (final v in media.videos) {
      await media.bind(v.id, owner, id);
    }
    final catalog = BoundSummaryCatalog(
      film(id, 'QNB-M174', MovieSource.anime),
    );
    await match(media, catalog);
    expect(catalog.requests, 1);
    expect(media.forMovie(owner, id), hasLength(2));
    expect(media.matches[owner]![id]!.movieSource, MovieSource.anime);
    await match(media, catalog);
    expect(catalog.requests, 1);
  });
  test('session revision guard drops late DB results', () async {
    final media = await indexed([video]);
    final pending = Completer<ContentPage>();
    final repo = SearchLanes((q, p, u) => pending.future);
    var current = true;
    final result = match(media, repo, current: () => current);
    current = false;
    pending.complete(ContentPage([film('javdb:movie:a', 'DEMO-123')], null));
    await result;
    expect(media.videos.single.bindings, isEmpty);
  });
}
