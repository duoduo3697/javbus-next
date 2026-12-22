import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/backup/backup_data.dart';
import 'package:jnext/features/backup/backup_models.dart';
import 'package:jnext/features/backup/backup_repository.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_data_test.dart' show pixel;
import 'support/backup_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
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
      SavedImagesRepository(
        store,
        () async => Directory('${root.path}/images'),
      ),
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
