import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/backup/backup_data.dart';
import 'package:jnext/features/backup/backup_archive.dart';
import 'package:crypto/crypto.dart';
import 'package:jnext/features/backup/backup_models.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/backup_fakes.dart';

const pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==';
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late MemoryBackupStore store;
  late FileBackupPlatform platform;
  late SharedPreferences prefs;
  late BackupData data;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('jnext-backup-data-');
    store = MemoryBackupStore();
    platform = FileBackupPlatform(dir);
    SharedPreferences.setMockInitialValues({
      'theme': 'dark',
      'history.search': ['one'],
      'zip.activation.v1': true,
      'cookie': 'must-not-export',
    });
    prefs = await SharedPreferences.getInstance();
    data = BackupData(
      store,
      prefs,
      platform,
      SavedImagesRepository(store, () async => Directory('${dir.path}/images')),
    );
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });
  BackupPlan plan(List<String> modules, List<String> owners) => BackupPlan(
    id: 'fixture',
    name: 'fixture',
    owners: owners,
    modules: modules,
  );

  test('fixed v1 eight-module archive restores through production adapters without credentials or live sends', () async {
    final source = File('test/fixtures/backup/v1-all-modules.jnext');
    expect(
      (await sha256.bind(source.openRead()).first).toString(),
      'c94d0c11d22b61f830f7193ef800f50d448e91836702839046ba207315318759',
    );
    final bundle = await runBackupArchive<BackupBundle>({
      'path': source.path,
      'quota': 32 * 1024 * 1024,
    });
    expect(bundle.modules, hasLength(8));
    expect(bundle.count, 19);
    final video = bundle.modules['local_media']!.singleWhere(
      (r) => r.kind == 'video',
    );
    final image = bundle.modules['saved_images']!.single;
    final result = await data.prepareRestore(
      bundle,
      bundle.modules.keys.toSet(),
      {image.identity: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png'},
      {
        video.id: {
          'directory': 'new-grant',
          'file': 'new-file',
          'parent': '恢复目录',
          'directoryName': '恢复目录',
          'bytes': video.data['bytes'],
        },
      },
    );
    await store.mergeBackup(result.snapshot);
    expect(await store.favorites(owner: 'javbus:user:123'), {
      'javbus:movie:FIXTURE-1',
    });
    expect(await store.favorites(owner: 'javbus:user:456'), isEmpty);
    expect(store.values['cinema/entry/Q1'], contains('兼容性测试记录'));
    expect(store.values['maker-follows/javbus:user:123'], contains('示例制作商'));
    expect(
      store
          .values['local-media/progress/${LocalVideo(directory: 'new-grant', file: 'new-file', name: 'fixture.mp4', parent: '恢复目录', bytes: 2919).id}'],
      '1536',
    );
    expect(
      store.values.keys.where((k) => k.startsWith('backup/imported-pending/')),
      hasLength(1),
    );
    expect(store.values.keys.any((k) => k.startsWith('pm-pending/')), isFalse);
    expect(result.preferences, {
      'theme': 'dark',
      'history.search': ['示例搜索'],
    });
  });
  test(
    'malformed cache summaries fail before any local records are merged',
    () async {
      final bundle = BackupBundle(
        id: 'bad-cache',
        created: '2026-12-22T00:00:00Z',
        updated: '2026-12-22T00:00:00Z',
        modules: {
          'online_favorites': [
            const BackupRecord(
              'javbus:user:123',
              'javbus:movie:FIXTURE-1',
              'favorite',
              {
                'summary': {'title': false},
              },
            ),
          ],
        },
      );
      await expectLater(
        data.prepareRestore(bundle, {'online_favorites'}, {}, {}),
        throwsA(isA<BackupFailure>()),
      );
      expect(store.values, isEmpty);
    },
  );
  test('scope is stable and images-only export never decodes unrelated damaged state', () async {
    for (final owner in ['javbus:user:123', 'javbus:user:456']) {
      await data.images.add(
        owner,
        const ImagePostSource(
          id: 'javbus:post:1',
          title: '虚构帖子',
          author: '示例作者',
        ),
        'https://images.example.invalid/one.png',
        base64Decode(pixel),
      );
    }
    store.values['local-media/index-v1'] = '{damaged';
    store.values['site-post-pending/javbus:user:123'] = 'not-json';
    store.drafts['javbus:user:123:draft'] = 'not-json';
    final capture = await data.capture(
      plan(['saved_images'], ['javbus:user:123']),
      check: () {},
      progress: (_, _) {},
    );
    expect(capture.bundle.modules.keys, ['saved_images']);
    expect(
      capture.bundle.modules['saved_images']!.single.owner,
      'javbus:user:123',
    );
    final json = jsonEncode(
      capture.bundle.modules['saved_images']!.single.toJson(),
    );
    expect(json, isNot(contains('javbus:user:456')));
    expect(json, isNot(contains(dir.path)));
    expect(capture.media, hasLength(1));
  });

  test('settings preserve legacy, Bus and DB movie ranges and reject invalid options', () async {
    for (final key in [
      'library.movieRange',
      'library.bus.movieRange',
      'library.db.movieRange',
    ]) {
      await prefs.setString(
        key,
        key == 'library.bus.movieRange' ? 'magnet' : 'all',
      );
      expect(
        () => validateBackupPreference(key, 'unknown'),
        throwsA(isA<BackupFailure>()),
      );
    }
    final capture = await data.capture(
      plan(['settings'], ['device']),
      check: () {},
      progress: (_, _) {},
    );
    expect(
      capture.bundle.modules['settings']!.map((r) => r.id),
      containsAll([
        'library.movieRange',
        'library.bus.movieRange',
        'library.db.movieRange',
      ]),
    );
  });

  test(
    'local playlists round trip with the selected online favorites owner',
    () async {
      const key = 'favorite-playlists/javbus:user:123/regular';
      const value = '[{"id":"1","name":"周末","members":["JNX-1"]}]';
      store.values[key] = value;
      store.values['favorite-playlists/javbus:user:456/fc2'] = value;
      final capture = await data.capture(
        plan(['online_favorites'], ['javbus:user:123']),
        check: () {},
        progress: (_, _) {},
      );
      expect(
        capture.bundle.modules['online_favorites']!.single.kind,
        'favorite-playlists',
      );
      store.values.clear();
      final restored = await data.prepareRestore(
        capture.bundle,
        {'online_favorites'},
        {},
        {},
      );
      await store.mergeBackup(restored.snapshot);
      expect(store.values[key], value);
      expect(store.values['favorite-playlists/javbus:user:456/fc2'], isNull);
    },
  );

  test('normal preferences exclude activation, credentials, grants and execution plans', () async {
    store.values['backup/plan/secret-folder'] =
        '{"folder":"do-not-copy-grant"}';
    final capture = await data.capture(
      plan(['settings'], ['device']),
      check: () {},
      progress: (_, _) {},
    );
    final ids = capture.bundle.modules['settings']!.map((r) => r.id).toSet();
    expect(ids, {'theme', 'history.search'});
    final json = jsonEncode(
      capture.bundle.modules['settings']!.map((r) => r.toJson()).toList(),
    );
    for (final secret in [
      'must-not-export',
      'do-not-copy-grant',
      'zip.activation',
    ]) {
      expect(json, isNot(contains(secret)));
    }
  });

  test('local videos preserve selected account bindings, groups and millisecond progress', () async {
    final source = await File('${dir.path}/movie.mp4')
        .writeAsBytes(List.generate(4096, (i) => i % 251));
    final video = LocalVideo(
      directory: 'original-grant',
      file: 'original-file',
      name: 'movie.mp4',
      parent: '原目录',
      bytes: 4096,
      bindings: const {
        'javbus:user:123': 'javdb:movie:a1',
        'javbus:user:456': 'javbus:movie:b1',
      },
    );
    store.values['local-media/index-v1'] = jsonEncode({
      'directories': [
        {'token': 'original-grant', 'name': '原目录'},
      ],
      'videos': [video.toJson()],
      'filmGroups': {
        'javbus:user:123': [
          {
            'id': 'group-1',
            'name': '收藏组',
            'files': [video.id],
          },
        ],
        'javbus:user:456': [
          {
            'id': 'other-group',
            'name': '其他账号组',
            'files': [video.id],
          },
        ],
      },
    });
    store.values['local-media/progress/${video.id}'] = '1234';
    store.values['local-media/recent-v1'] = jsonEncode(
      LocalResume(
        video.id,
        const Duration(milliseconds: 1234),
        const Duration(milliseconds: 9000),
      ).toJson(),
    );
    platform.sources[video.id] = source.path;
    final capture = await data.capture(
      plan(['local_media'], ['device', 'javbus:user:123']),
      check: () {},
      progress: (_, _) {},
    );
    final records = capture.bundle.modules['local_media']!,
        saved = records.singleWhere((r) => r.kind == 'video');
    expect(saved.data['bindings'], {'javbus:user:123': 'javdb:movie:a1'});
    expect(capture.bundle.owners, {'device', 'javbus:user:123'});
    expect(records.any((r) => r.owner == 'javbus:user:456'), isFalse);
    final json = jsonEncode(records.map((r) => r.toJson()).toList());
    expect(json, isNot(contains('original-grant')));
    expect(json, isNot(contains('original-file')));
    final target = MemoryBackupStore();
    final restore = BackupData(target, prefs, platform, data.images);
    final result = await restore.prepareRestore(
      capture.bundle,
      {'local_media'},
      {},
      {
        saved.id: {
          'directory': 'new-grant',
          'file': 'new-file',
          'parent': '恢复目录',
          'directoryName': '恢复目录',
          'bytes': 4096,
        },
      },
    );
    final index = jsonDecode(
      result.snapshot.replacements['local-media/index-v1']!.after,
    ) as Map;
    final newVideo = LocalVideo.fromJson(
      Map<String, dynamic>.from((index['videos'] as List).single as Map),
    );
    expect(newVideo.bindings, {'javbus:user:123': 'javdb:movie:a1'});
    expect(
      result.snapshot.records['local-media/progress/${newVideo.id}'],
      '1234',
    );
    expect(jsonDecode(result.snapshot.records['local-media/recent-v1']!), {
      'file': newVideo.id,
      'position': 1234,
      'duration': 9000,
    });
    expect((index['filmGroups'] as Map)['javbus:user:123'].single['files'], [
      newVideo.id,
    ]);
    expect(result.snapshot.records['backup-media-id/${newVideo.id}'], saved.id);
    for (final lease in capture.leases) {
      await platform.closeMedia(lease);
    }
    expect(platform.openLeases, isEmpty);
  });

  test(
    'repairs remap only the replaced files across groups, playback and aliases',
    () async {
      const indexKey = 'local-media/index-v1',
          recentKey = 'local-media/recent-v1';
      const owner = 'javbus:user:123', other = 'javbus:user:456';
      LocalVideo file(String id, String name) => LocalVideo(
        directory: 'old',
        file: id,
        name: name,
        parent: 'folder',
        bytes: 10,
      );
      final first = file('v1', 'same.mp4');
      final second = file('v2', 'same.mp4').copy(
        bindings: const {
          owner: 'javbus:movie:local',
          other: 'javbus:movie:other',
        },
      );
      final photos = [for (var i = 1; i <= 3; i++) file('p$i', 'photo.png')];
      final original = jsonEncode({
        'directories': [const MediaDirectory('old', 'folder').toJson()],
        'videos': [first.toJson(), second.toJson()],
        'images': [for (final p in photos) p.toJson()],
        'filmGroups': {
          for (final key in [owner, other])
            key: [
              LocalFilmGroup('group', '影片', {second.id, first.id}).toJson(),
            ],
        },
        'imageGroups': {
          owner: [
            LocalFilmGroup('photos', '相册', {
              for (final p in photos) p.id,
            }).toJson(),
          ],
        },
      });
      store.values[indexKey] = original;
      store.values[recentKey] = jsonEncode({
        'file': second.id,
        'position': 111,
      });
      store.values['local-media/progress/${second.id}'] = '111';
      final alias = backupIdentity(['previous-device', second.file]);
      store.values['backup-media-id/${second.id}'] = alias;
      String key(LocalVideo f) => backupIdentity(['video', f.id]);
      final bundle = BackupBundle(
        id: 'fixture',
        created: '',
        updated: '',
        modules: {
          'local_media': [
            BackupRecord('device', alias, 'video', {
              'name': second.name,
              'bytes': 10,
              'bindings': {owner: 'javbus:movie:new'},
            }),
            for (final p in [photos.last, photos.first])
              BackupRecord('device', key(p), 'picture', {'name': p.name}),
          ],
        },
      );
      Map<String, dynamic> dest(String name) => {
        'directory': 'restored',
        'file': name,
        'parent': 'new',
        'directoryName': 'new',
        'bytes': 10,
      };
      final targets = {
        alias: dest('new-video'),
        key(photos.last): dest('new-last'),
        key(photos.first): dest('new-first'),
      };
      for (final preferBackup in [false, true]) {
        final result = await data.prepareRestore(
          bundle,
          {'local_media'},
          {},
          targets,
          preferBackup: preferBackup,
        );
        final snapshot = result.snapshot;
        expect(result.conflicts, 1);
        expect(snapshot.replacements[indexKey]!.before, original);
        final index = jsonDecode(snapshot.replacements[indexKey]!.after);
        final videos = (index['videos'] as List)
            .map((v) => LocalVideo.fromJson(backupMap(v)))
            .toList();
        expect(videos.map((v) => v.file), ['v1', 'new-video']);
        expect(videos.last.bindings, {
          owner: preferBackup ? 'javbus:movie:new' : 'javbus:movie:local',
          other: 'javbus:movie:other',
        });
        final id = videos.last.id;
        for (final account in [owner, other]) {
          expect(index['filmGroups'][account].single['files'], [id, first.id]);
        }
        expect(snapshot.records['local-media/progress/$id'], '111');
        expect(snapshot.records['backup-media-id/$id'], alias);
        expect(jsonDecode(snapshot.replacements[recentKey]!.after)['file'], id);
        final images = (index['images'] as List)
            .map((v) => LocalVideo.fromJson(backupMap(v)))
            .toList();
        expect(images.map((p) => p.file), ['p2', 'new-last', 'new-first']);
        expect(index['imageGroups'][owner].single['files'], [
          images.last.id,
          photos[1].id,
          images[1].id,
        ]);
        expect(index['directories'], hasLength(2));
        expect(store.values[indexKey], original);
      }
    },
  );

  test('match summaries require the same owner and film even when metadata comes first', () async {
    const owner = 'javbus:user:123';
    const movie = CatalogItem(
      id: 'javbus:movie:one',
      kind: ContentKind.movie,
      title: '示例',
      subtitle: '',
      body: '',
    );
    final id = backupIdentity(['video', 'demo']);
    Future<void> prepare(String account) async {
      final bundle = BackupBundle(
        id: 'fixture',
        created: '',
        updated: '',
        modules: {
          'local_media': [
            BackupRecord(account, movie.id, 'match', {
              'value': CacheSnapshots.item(movie),
            }),
            BackupRecord('device', id, 'video', {
              'name': 'demo.mp4',
              'bytes': 10,
              'bindings': {owner: movie.id},
            }),
          ],
        },
      );
      final result = await data.prepareRestore(
        bundle,
        {'local_media'},
        {},
        {
          id: {
            'directory': 'dir',
            'file': 'v',
            'parent': '',
            'directoryName': 'folder',
            'bytes': 10,
          },
        },
      );
      final index = jsonDecode(
        result.snapshot.replacements['local-media/index-v1']!.after,
      );
      expect(index['matches'][owner][movie.id], CacheSnapshots.item(movie));
    }

    await prepare(owner);
    await expectLater(
      prepare('javbus:user:456'),
      throwsA(isA<BackupFailure>()),
    );
  });

  test('restored uncertain submissions are quarantined and never activate live sends', () async {
    final bundle = BackupBundle(
      id: 'pending',
      created: '2026-12-22T00:00:00Z',
      updated: '2026-12-22T00:00:00Z',
      modules: {
        'pending_submissions': [
          const BackupRecord('javbus:user:123', 'pending', 'pm-pending', {
            'value': {
              'uid': '789',
              'body': '虚构的待核对消息',
              'cookie': 'do-not-restore',
              'formhash': 'drop-me',
            },
          }),
        ],
      },
    );
    final restored = await data.prepareRestore(
      bundle,
      {'pending_submissions'},
      {},
      {},
    );
    expect(
      restored.snapshot.records.keys.single,
      startsWith('backup/imported-pending/'),
    );
    expect(
      restored.snapshot.records.keys.any((k) => k.startsWith('pm-pending/')),
      isFalse,
    );
    final text = restored.snapshot.records.values.single;
    expect(text, contains('虚构的待核对消息'));
    expect(text, isNot(contains('do-not-restore')));
    expect(text, isNot(contains('drop-me')));
  });

  test('wrong preference types cannot break normal startup', () async {
    for (final value in [
      true,
      123,
      ['dark'],
    ]) {
      final bundle = BackupBundle(
        id: 'bad-type',
        created: '2026-12-22T00:00:00Z',
        updated: '2026-12-22T00:00:00Z',
        modules: {
          'settings': [
            BackupRecord('device', 'theme', 'preference', {'value': value}),
          ],
        },
      );
      await expectLater(
        data.prepareRestore(bundle, {'settings'}, {}, {}),
        throwsA(isA<BackupFailure>()),
      );
    }
  });

  test('cross-site bindings allowed by production remain valid; foreign scope payloads fail before commit', () async {
    expect(validBackupBinding('javbus:user:123', 'javdb:movie:a1'), isTrue);
    expect(validBackupBinding('javdb:user:456', 'javbus:movie:b1'), isFalse);
    final bundle = BackupBundle(
      id: 'bad',
      created: '2026-12-22T00:00:00Z',
      updated: '2026-12-22T00:00:00Z',
      modules: {
        'settings': [
          const BackupRecord('javbus:user:123', 'theme', 'preference', {
            'value': 'light',
          }),
        ],
      },
    );
    await expectLater(
      data.prepareRestore(bundle, {'settings'}, {}, {}),
      throwsA(isA<BackupFailure>()),
    );
    expect(store.values, isEmpty);
    expect(prefs.getString('theme'), 'dark');
  });
}
