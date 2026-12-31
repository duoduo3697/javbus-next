import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/backup/backup_data.dart';
import 'package:jnext/features/backup/backup_models.dart';
import 'package:jnext/features/backup/backup_repository.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_data_test.dart' show pixel;
import 'support/backup_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  var directoryCalls = 0;
  late MemoryBackupStore store;
  late FileBackupPlatform platform;
  late BackupData data;
  late BackupRepository repository;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('jnext-backup-repository-');
    store = MemoryBackupStore();
    platform = FileBackupPlatform(root);
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    final prefs = await SharedPreferences.getInstance();
    data = BackupData(
      store,
      prefs,
      platform,
      SavedImagesRepository(store, () async {
        directoryCalls++;
        return Directory('${root.path}/images');
      }),
    );
    repository = BackupRepository(data, platform);
    await repository.load();
  });
  tearDown(() async {
    repository.dispose();
    await root.delete(recursive: true);
  });
  BackupPlan plan(List<String> modules) => BackupPlan(
    id: backupId(),
    name: '虚构备份',
    owners: const ['device', 'javbus:user:123'],
    modules: modules,
    folder: 'fixture-target',
  );
  Future<BackupBundle> exportImport(BackupPlan p) async {
    await repository.savePlan(p);
    await repository.export(repository.plans.single);
    platform.selectedInput = repository.plans.single.lastFile;
    return (await repository.inspect())!;
  }

  BackupPlan content(List<String> modules) =>
      plan(modules).change({'allOwners': true, 'includeVideos': false});
  Future<SavedPostImage> addPicture(String owner, String post) =>
      data.images.add(
        owner,
        ImagePostSource(id: 'javbus:post:$post', title: '示例', author: '示例'),
        'https://example.invalid/shared.png',
        base64Decode(pixel),
      );
  Future<BackupBundle> updateImages({bool skip = false}) async {
    await repository.export(repository.plans.single, skipMissing: skip);
    platform.selectedInput = repository.plans.single.lastFile;
    return (await repository.inspect())!;
  }

  const a = 'javbus:user:100', b = 'javbus:user:200';
  test('forget unavailable file keeps the actual file and resets only its update target', () async {
    await exportImport(content(['settings']));
    final f = (await repository.files()).single;
    final file = File(f.token);
    final path = file.path;
    final moved = await file.rename('$path.moved');
    final missing = (await repository.files()).single;
    expect(missing.state, 'missing');
    await moved.rename(path);
    await expectLater(
      repository.forgetFile(missing),
      throwsA(isA<BackupFailure>()),
    );
    await file.rename('$path.moved');
    await repository.forgetFile(missing);
    expect(await moved.exists(), isTrue);
    expect(await repository.files(), isEmpty);
    expect(repository.plans.single.lastFile, isNull);
    expect(repository.plans.single.lastRun, isNull);
    await repository.export(repository.plans.single);
    expect((await repository.files()).single.available, isTrue);
    expect(await moved.exists(), isTrue);
  });
  test('forget retired changed file leaves external bytes alone', () async {
    await exportImport(content(['settings']));
    final f = (await repository.files()).single;
    await repository.removePlan(repository.plans.single);
    final file = await File(f.token).writeAsString('other content');
    final changed = (await repository.files()).single;
    expect(changed.state, 'changed');
    await repository.forgetFile(changed);
    expect(repository.retired, isEmpty);
    expect(await file.readAsString(), 'other content');
  });
  test(
    'changed output is not overwritten even if its length still matches',
    () async {
      final bundle = await exportImport(content(['settings']));
      final plan = repository.plans.single;
      final original = File(plan.lastFile!);
      final bytes = await original.readAsBytes();
      bytes.last ^= 1;
      await original.writeAsBytes(bytes, flush: true);
      await expectLater(
        repository.export(plan),
        throwsA(
          isA<BackupFailure>().having(
            (e) => e.message,
            'message',
            contains('已变化'),
          ),
        ),
      );
      expect(await original.readAsBytes(), bytes);
      expect(repository.plans.single.lastFile, plan.lastFile);
      expect(platform.outputs, hasLength(1));
      await repository.discard(bundle);
    },
  );

  test(
    'production import filters old site snapshots and pending messages',
    () async {
      platform.selectedInput = 'test/fixtures/backup/v1-all-modules.jnext';
      final original = (await repository.inspect())!;
      expect(original.modules, contains('online_favorites'));
      expect(original.modules, contains('pending_submissions'));
      final visible = importable(original);
      expect(visible.modules, isNot(contains('online_favorites')));
      expect(visible.modules, isNot(contains('pending_submissions')));
      expect(
        visible.modules.keys.map(categoryOf).toSet(),
        backupChoices.keys.toSet(),
      );
      expect(visible.sourcePath, original.sourcePath);
      await repository.discard(original);
    },
  );
  test(
    'image lookup, export, preview and restore avoid repeated full reads',
    () async {
      for (var i = 1; i <= 10; i++) {
        await addPicture(a, '$i');
      }
      final reads = store.imageReads;
      directoryCalls = 0;
      final bundle = await exportImport(content(['saved_images']));
      final exportCalls = directoryCalls;
      directoryCalls = 0;
      store.snapshots = 0;
      final links = await repository.resolveMedia(bundle);
      await repository.preview(bundle, {'saved_images'}, links);
      final previewCalls = directoryCalls;
      await repository.restore(bundle, {'saved_images'});
      expect([reads, exportCalls, previewCalls, store.snapshots], [1, 1, 1, 3]);
    },
  );
  test(
    'preview distinguishes a broken photo from a different local original',
    () async {
      final image = await addPicture(a, '1');
      final bundle = await exportImport(content(['saved_images']));
      final file = await data.images.file(a, image);
      Future<RestorePreview> preview() =>
          repository.preview(bundle, {'saved_images'}, MediaLinks());
      expect((await preview()).duplicates, 1);
      await file.writeAsBytes([1, 2, 3]);
      expect((await preview()).repaired, 1);
      await repository.restore(bundle, {'saved_images'});
      final bytes = base64Decode(pixel);
      expect(await file.readAsBytes(), bytes);
      await file.writeAsBytes([...bytes, 1]);
      expect((await preview()).differences.single.title, '收藏图片');
      await repository.restore(bundle, {'saved_images'});
      expect(await file.length(), bytes.length + 1);
      await repository.restore(bundle, {'saved_images'}, preferBackup: true);
      expect(await file.readAsBytes(), bytes);
    },
  );
  test(
    'unselected pictures remain intact when updating settings alone',
    () async {
      final image = await addPicture(a, '1');
      await exportImport(content(['saved_images']));
      await data.images.remove(a, image);
      await repository.savePlan(
        repository.plans.single.change({
          'modules': ['settings'],
        }),
      );
      final updated = await updateImages();
      expect(updated.modules['saved_images'], hasLength(1));
      expect(updated.modules['settings'], isNotEmpty);
    },
  );
  test(
    'image updates mirror cancellations even when the last image is removed',
    () async {
      final x = await addPicture(a, '1'),
          y = await addPicture(a, '2'),
          z = await addPicture(b, '1');
      final first = await exportImport(content(['saved_images']));
      expect(first.count, 3);
      await data.images.remove(a, x);
      final second = await updateImages();
      expect(second.count, 2);
      expect(
        second.modules['saved_images']!.map((r) => r.owner),
        unorderedEquals([a, b]),
      );
      await data.images.remove(a, y);
      await data.images.remove(b, z);
      final last = await updateImages();
      expect(last.count, 0);
      expect(last.revision, 3);
    },
  );
  test(
    'identical bytes restore to independent files for each post and account',
    () async {
      await addPicture(a, '1');
      await addPicture(a, '2');
      await addPicture(b, '1');
      final bundle = await exportImport(content(['saved_images']));
      for (final owner in [a, b]) {
        for (final im in await data.images.list(owner)) {
          await data.images.remove(owner, im);
        }
      }
      final restored = await repository.restore(bundle, {'saved_images'});
      expect(restored['restoredFiles'], 3);
      final entries = await data.images.list(a);
      expect(entries[0].file, isNot(entries[1].file));
      await data.images.remove(a, entries[0]);
      for (final owner in [a, b]) {
        final single = (await data.images.list(owner)).single;
        expect(
          await (await data.images.file(owner, single)).readAsBytes(),
          base64Decode(pixel),
        );
      }
    },
  );
  test('explicitly skipped missing image retains its old original but not cancelled siblings', () async {
    final missing = await addPicture(a, '1'),
        cancelled = await addPicture(a, '2');
    await exportImport(content(['saved_images']));
    await (await data.images.file(a, missing)).delete();
    await data.images.remove(a, cancelled);
    await expectLater(
      repository.export(repository.plans.single),
      throwsA(isA<BackupFailure>()),
    );
    final updated = await updateImages(skip: true);
    expect(updated.partial, isTrue);
    expect(updated.count, 1);
    await repository.restore(updated, {'saved_images'});
    expect(
      await (await data.images.file(a, missing)).readAsBytes(),
      base64Decode(pixel),
    );
  });
  test('repair broken original and roll back replacement on failure', () async {
    final image = await addPicture(a, '1');
    final bundle = await exportImport(content(['saved_images']));
    final file = await data.images.file(a, image);
    await file.writeAsBytes([1, 2, 3]);
    store.failMerge = true;
    await expectLater(
      repository.restore(bundle, {'saved_images'}),
      throwsA(isA<BackupFailure>()),
    );
    expect(await file.readAsBytes(), [1, 2, 3]);
    store.failMerge = false;
    final report = await repository.restore(bundle, {'saved_images'});
    expect(report['repaired'], 1);
    expect(await file.readAsBytes(), base64Decode(pixel));
  });
  test('new plans isolate local aliases, guest notes and searches from website data', () async {
    store.values['maker-follows/$a'] = jsonEncode({
      'entries': {
        'javbus:studio:sample': {
          'name': '示例',
          'followed': true,
          'alias': '别名',
          'prefixes': ['ABC'],
        },
      },
    });
    store.values['cinema/entry/Q1'] = jsonEncode({
      'favorite': true,
      'rating': 3,
      'note': '示例',
    });
    await data.preferences.setStringList('history.search', ['搜索']);
    final bundle = await exportImport(content(['settings', 'reading_history']));
    expect(
      bundle.modules.keys,
      containsAll(['settings', 'searches', 'maker_options', 'guest_library']),
    );
    expect(bundle.modules.keys, isNot(contains('online_favorites')));
    expect(
      jsonEncode(bundle.modules['maker_options']!.first.data),
      isNot(contains('"followed":true')),
    );
    await data.preferences.setString('theme', 'light');
    store.values.remove('maker-follows/$a');
    final input = importable(bundle);
    await repository.restore(
      input,
      input.modules.keys.toSet(),
      preferBackup: true,
    );
    expect(data.preferences.getString('theme'), 'dark');
    expect(store.values['maker-follows/$a'], contains('别名'));
    expect(
      store.values['maker-follows/$a'],
      isNot(contains('"followed":true')),
    );
  });
  test('metadata-only video keeps pending progress across devices and can be linked later', () async {
    const movie = CatalogItem(
      id: 'javbus:movie:demo',
      kind: ContentKind.movie,
      title: '示例',
      subtitle: '',
      body: '',
    );
    const old = LocalVideo(
      directory: 'old',
      file: 'a',
      name: 'demo.mp4',
      parent: '测试',
      bytes: 10,
      bindings: {a: 'javbus:movie:demo'},
    );
    const next = LocalVideo(
      directory: 'new',
      file: 'b',
      name: 'demo.mp4',
      parent: '测试',
      bytes: 10,
    );
    void register(LocalVideo video) {
      store.values['local-media/index-v1'] = jsonEncode({
        'directories': [
          {'token': video.directory, 'name': '测试'},
        ],
        'videos': [video.toJson()],
        'matches': {
          if (video == old) a: {movie.id: CacheSnapshots.item(movie)},
        },
        'filmGroups': {},
      });
    }

    register(old);
    store.values['local-media/progress/${old.id}'] = '6300';
    final bundle = await exportImport(content(['local_media']));
    expect(assetsOf(bundle).single.data.containsKey('mediaPath'), isFalse);
    store.values.remove('local-media/index-v1');
    final report = await repository.restore(bundle, {'media_library'});
    expect(report['unlinked'], 1);
    final pending = (await repository.pendingMedia()).values.single;
    final match = pending.modules['local_media']!.singleWhere(
      (r) => r.kind == 'match',
    );
    expect((match.owner, match.id), (a, movie.id));
    register(next);
    platform.sources[next.id] = (await File(
      '${root.path}/test.mp4',
    ).writeAsBytes(List.filled(10, 1))).path;
    final links = await repository.resolveMedia(pending);
    expect(links.matched.length, 1);
    await repository.linkPending(pending, links);
    expect(store.values['local-media/progress/${next.id}'], '6300');
    final index = jsonDecode(store.values['local-media/index-v1']!);
    expect(index['matches'][a][movie.id], CacheSnapshots.item(movie));
    expect(await repository.pendingMedia(), isEmpty);
  });
  test(
    'local picture originals and picture groups round trip independently',
    () async {
      final source = await File('${root.path}/a.png')
          .writeAsBytes(base64Decode(pixel));
      final photo = LocalVideo(
        directory: 'a',
        file: 'b',
        name: 'a.png',
        parent: '图片',
        bytes: await source.length(),
      );
      platform.sources[photo.id] = source.path;
      store.values['local-media/index-v1'] = jsonEncode({
        'videos': [],
        'directories': [],
        'images': [photo.toJson()],
        'imageGroups': {
          a: [
            {
              'id': 'g',
              'name': '示例',
              'files': [photo.id],
            },
          ],
        },
      });
      final bundle = await exportImport(
        content(['local_media']).change({'includePictures': true}),
      );
      store.values.remove('local-media/index-v1');
      final report = await repository.restore(bundle, {
        'media_library',
      }, videoFolder: 'dir');
      expect(report['restoredFiles'], 1);
      final index = jsonDecode(store.values['local-media/index-v1']!);
      final image = LocalVideo.fromJson(backupMap(index['images'].single));
      expect(index['imageGroups'][a].single['files'], [image.id]);
      expect(
        await File(platform.sources[image.id]!).readAsBytes(),
        base64Decode(pixel),
      );
      expect(
        (await repository.restore(bundle, {'media_library'}))['restoredFiles'],
        0,
      );
    },
  );
  test(
    'deleting plan retains file ledger and cleaning staging spares live inputs',
    () async {
      final bundle = await exportImport(content(['settings']));
      await repository.removePlan(repository.plans.single);
      expect(repository.retired.single.files.length, 1);
      final tmp = Directory(
        '${File(bundle.sourcePath!).parent.path}/task-${backupId()}',
      );
      await tmp.create();
      await File('${tmp.path}/stub').writeAsBytes([1, 2]);
      expect(await repository.temporaryBytes(clean: true), 2);
      expect(await File(bundle.sourcePath!).exists(), isTrue);
    },
  );

  test(
    'mode changes keep independent snapshots registered for later retention',
    () async {
      final initial = plan(['settings']).change({'update': false});
      await repository.savePlan(initial);
      await repository.export(repository.plans.single);
      final first = repository.plans.single.lastFile!;
      await repository.export(repository.plans.single);
      final second = repository.plans.single.lastFile!;
      await repository.savePlan(
        repository.plans.single.change({'update': true}),
      );
      await repository.export(repository.plans.single);
      await repository.export(repository.plans.single);
      expect(repository.plans.single.files, hasLength(3));
      expect(
        repository.plans.single.files.map((f) => f['file']),
        containsAll([first, second]),
      );
      await repository.savePlan(
        repository.plans.single.change({'update': false, 'keep': 3}),
      );
      await repository.export(repository.plans.single);
      expect(repository.plans.single.files, hasLength(3));
      expect(await File(first).exists(), isFalse);
      expect(await File(second).exists(), isTrue);
    },
  );
  test('a headless backup preserves a live restore preview; a fresh foreground reclaims abandoned copies', () async {
    final bundle = await exportImport(plan(['settings']));
    final selected = bundle.sourcePath!;
    platform.background = true;
    final background = BackupRepository(data, platform);
    await background.export(repository.plans.single);
    expect(await File(selected).exists(), isTrue);
    background.dispose();
    platform.background = false;
    await repository.restore(bundle, {'settings'});
    expect(await File(selected).exists(), isTrue);
    repository.dispose();
    repository = BackupRepository(data, platform);
    await repository.initializeForeground();
    expect(await File(selected).exists(), isFalse);
  });

  test('repeat import skips intact image; missing original is repaired without a second record', () async {
    final image = await data.images.add(
      'javbus:user:123',
      const ImagePostSource(id: 'javbus:post:1', title: '虚构帖子', author: '虚构作者'),
      'https://example.invalid/image.png',
      base64Decode(pixel),
    );
    final bundle = await exportImport(plan(['saved_images']));
    final original = await data.images.file('javbus:user:123', image);
    final first = await repository.restore(bundle, {'saved_images'});
    expect(first['restoredFiles'], 0);
    expect(first['duplicates'], 1);
    await original.delete();
    final repaired = await repository.restore(bundle, {'saved_images'});
    expect(repaired['restoredFiles'], 1);
    expect(await original.readAsBytes(), base64Decode(pixel));
    expect(await data.images.list('javbus:user:123'), hasLength(1));
    expect(await data.images.list('javbus:user:456'), isEmpty);
    expect(await store.records('backup/restore-commit/'), isEmpty);
    await repository.discard(bundle);
  });
  test('video import repairs missing original and retains stable identity/progress across re-imports', () async {
    final source = await File('${root.path}/source.mp4')
        .writeAsBytes(List.generate(4096, (i) => i % 251));
    final video = LocalVideo(
      directory: 'original-grant',
      file: 'original-file',
      name: 'fixture.mp4',
      parent: '虚构目录',
      bytes: 4,
      bindings: const {'javbus:user:123': 'javdb:movie:fixture'},
    );
    store.values['local-media/index-v1'] = jsonEncode({
      'directories': [
        {'token': video.directory, 'name': video.parent},
      ],
      'videos': [video.toJson()],
      'matches': {},
      'filmGroups': {},
    });
    store.values['local-media/progress/${video.id}'] = '1536';
    platform.sources[video.id] = source.path;
    final bundle = await exportImport(plan(['local_media']));
    expect(bundle.modules['local_media']!.first.data['bytes'], 4096);
    final intact = await repository.restore(bundle, {
      'local_media',
    }, videoFolder: 'new-grant');
    expect(intact['restoredFiles'], 0);
    // Restore onto another device's empty local index.
    store.values.remove('local-media/index-v1');
    await repository.restore(bundle, {'local_media'}, videoFolder: 'new-grant');
    LocalVideo restored() => LocalVideo.fromJson(
      Map<String, dynamic>.from(
        jsonDecode(store.values['local-media/index-v1']!)['videos'].single
            as Map,
      ),
    );
    final old = restored();
    expect(store.values['local-media/progress/${old.id}'], '1536');
    expect(old.bindings, {'javbus:user:123': 'javdb:movie:fixture'});
    final repeat = await repository.restore(bundle, {
      'local_media',
    }, videoFolder: 'new-grant');
    expect(repeat['restoredFiles'], 0);
    await File(platform.sources[old.id]!).delete();
    final repaired = await repository.restore(bundle, {
      'local_media',
    }, videoFolder: 'new-grant');
    expect(repaired['restoredFiles'], 1);
    expect(restored().id, isNot(old.id));
    expect(store.values['local-media/progress/${restored().id}'], '1536');
    expect(
      (jsonDecode(store.values['local-media/index-v1']!)['videos'] as List),
      hasLength(1),
    );
    expect(platform.openLeases, isEmpty);
  });
  test('failed transaction removes only newly created files and leaves existing records untouched', () async {
    await data.images.add(
      'javbus:user:123',
      const ImagePostSource(id: 'javbus:post:1', title: '虚构帖子', author: '作者'),
      'https://example.invalid/a.png',
      base64Decode(pixel),
    );
    final bundle = await exportImport(plan(['saved_images']));
    final imageRows = store.values.keys
        .where((k) => k.startsWith('saved-images/'))
        .toList();
    for (final key in imageRows) {
      store.values.remove(key);
    }
    await Directory('${root.path}/images').delete(recursive: true);
    store.values['keep-me'] = 'untouched';
    store.failMerge = true;
    await expectLater(
      repository.restore(bundle, {'saved_images'}),
      throwsA(isA<BackupFailure>()),
    );
    expect(store.values['keep-me'], 'untouched');
    expect(
      (await data.images.directory())
          .listSync(recursive: true)
          .whereType<File>(),
      isEmpty,
    );
    expect(
      root.listSync().whereType<Directory>().any(
        (d) => d.path.split('/').last.startsWith('task-'),
      ),
      isFalse,
    );
  });
  test('failed publication preserves previous output and failed scheduler edit/remove rolls configuration back', () async {
    final p = plan(['settings']);
    await repository.savePlan(p);
    await repository.export(repository.plans.single);
    final original = repository.plans.single,
        bytes = await File(original.lastFile!).readAsBytes();
    platform.failPublish = true;
    await expectLater(
      repository.export(original),
      throwsA(isA<BackupFailure>()),
    );
    expect(await File(original.lastFile!).readAsBytes(), bytes);
    platform.failSchedule = true;
    await expectLater(
      repository.savePlan(original.change({'name': '未保存的更名'})),
      throwsA(isA<StateError>()),
    );
    expect(repository.plans.single.name, original.name);
    await expectLater(
      repository.removePlan(original),
      throwsA(isA<StateError>()),
    );
    expect(repository.plans.single.id, original.id);
    expect(platform.locked, isFalse);
  });
  test('existing preferences win and unsupported modules cannot be selected for restore', () async {
    final bundle = await exportImport(plan(['settings']));
    await data.preferences.setString('theme', 'light');
    final report = await repository.restore(bundle, {'settings'});
    expect(data.preferences.getString('theme'), 'light');
    expect(report['conflicts'], 1);
    await expectLater(
      repository.restore(bundle, {'unknown'}),
      throwsA(isA<BackupFailure>()),
    );
    expect(await store.records('backup/restore-commit/'), isEmpty);
  });
  test(
    'configuration validates bounds and native lock prevents overlapping tasks',
    () async {
      final p = plan(['settings']);
      await expectLater(
        repository.savePlan(p.change({'hour': 24})),
        throwsA(isA<BackupFailure>()),
      );
      platform.locked = true;
      await expectLater(repository.savePlan(p), throwsA(isA<BackupFailure>()));
      expect(repository.plans, isEmpty);
    },
  );
}
