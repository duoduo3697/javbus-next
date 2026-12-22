import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/backup/backup_archive.dart';
import 'package:jnext/features/backup/backup_models.dart';

const date = '2026-12-22T04:00:00.000Z';
const quota = 32 * 1024 * 1024;
void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('jnext-backup-codec-');
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });
  Future<Map<String, dynamic>> write(
    BackupBundle bundle, {
    Map<String, String> media = const {},
    String? existing,
    String name = 'backup.jnext',
  }) => runBackupArchive({
    'action': 'write',
    'bundle': bundle,
    'media': media,
    'existing': existing,
    'output': '${dir.path}/$name',
    'quota': quota,
    'appVersion': 'test',
  });
  Future<BackupBundle> read(String path, {int limit = quota, String? cancel}) =>
      runBackupArchive({'path': path, 'quota': limit, 'cancel': cancel});
  BackupBundle bundle(
    Map<String, List<BackupRecord>> modules, {
    List<String> omissions = const [],
  }) => BackupBundle(
    id: 'fixture',
    created: date,
    updated: date,
    modules: modules,
    omissions: omissions,
  );

  test(
    'immutable v1 fixture from an independent ZIP writer remains readable',
    () async {
      final restored = await read('test/fixtures/backup/v1-python.jnext');
      expect(restored.id, 'fixture-python-v1');
      expect(restored.modules['settings']!.single.data, {'value': 'dark'});
    },
  );
  test(
    'update preserves embedded media bytes; altered media is rejected',
    () async {
      final bytes = List<int>.generate(4096, (i) => i % 251);
      final hash = sha256.convert(bytes).toString(),
          path = 'media/videos/${sha256.convert(bytes)}.mp4';
      final media = await File('${dir.path}/movie.mp4').writeAsBytes(bytes);
      final initial = await write(
        bundle({
          'local_media': [
            BackupRecord('device', 'video', 'video', {
              'fileId': hash,
              'mediaPath': path,
            }),
          ],
        }),
        media: {path: media.path},
      );
      final updated = await write(
        bundle({'settings': []}),
        existing: initial['path'] as String,
        name: 'updated-media.jnext',
      );
      final extracted = await runBackupArchive<Map<String, String>>({
        'path': updated['path'],
        'quota': quota,
        'extractTo': '${dir.path}/extract',
        'selected': ['local_media'],
      });
      expect(await File(extracted[path]!).readAsBytes(), bytes);
      final input = InputFileStream(updated['path'] as String),
          output = OutputFileStream('${dir.path}/corrupt.jnext');
      final encoder = ZipEncoder(streamed: true)..startEncode(output);
      try {
        for (final f in ZipDecoder().decodeStream(input)) {
          encoder.add(
            ArchiveFile.bytes(
              f.name,
              f.name == path ? List.filled(bytes.length, 0) : f.readBytes()!,
            ),
          );
        }
        encoder.endEncode();
      } finally {
        input.closeSync();
        output.closeSync();
      }
      await expectLater(
        read('${dir.path}/corrupt.jnext'),
        throwsA(isA<BackupFailure>()),
      );
    },
  );

  test(
    'single jnext embeds bytes once while keeping independent account records',
    () async {
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
      );
      final hash = sha256.convert(bytes).toString(),
          path = 'media/images/${sha256.convert(bytes)}.png';
      final media = await File('${dir.path}/image.png').writeAsBytes(bytes);
      final records = [
        for (final owner in ['javbus:user:123', 'javbus:user:456'])
          BackupRecord(owner, 'image-1', 'image', {
            'fileId': hash,
            'mediaPath': path,
          }),
      ];
      final result = await write(
        bundle({'saved_images': records}),
        media: {path: media.path},
      );
      final restored = await read(result['path'] as String);
      expect(restored.modules['saved_images']!.map((r) => r.owner), [
        'javbus:user:123',
        'javbus:user:456',
      ]);
      final input = InputFileStream(result['path'] as String);
      try {
        final zip = ZipDecoder().decodeStream(input);
        expect(
          zip.files.where((f) => f.name.startsWith('media/')),
          hasLength(1),
        );
        expect(zip.find(path)!.compression, CompressionType.none);
        expect(zip.find(path)!.readBytes(), bytes);
      } finally {
        input.closeSync();
      }
    },
  );

  test(
    'update retains unselected modules, scopes and deleted source records',
    () async {
      final original = await write(
        bundle({
          'drafts': [
            const BackupRecord('javbus:user:123', 'draft-a', 'draft', {
              'body': 'old',
            }),
            const BackupRecord('javbus:user:456', 'draft-b', 'draft', {
              'body': 'other',
            }),
          ],
          'settings': [
            const BackupRecord('device', 'theme', 'preference', {
              'value': 'dark',
            }),
          ],
        }),
      );
      final before = await File(original['path'] as String).readAsBytes();
      final updated = await write(
        bundle({
          'drafts': [
            const BackupRecord('javbus:user:123', 'draft-a', 'draft', {
              'body': 'edited',
            }),
          ],
        }),
        existing: original['path'] as String,
        name: 'updated.jnext',
      );
      final decoded = await read(updated['path'] as String);
      expect(decoded.id, 'fixture');
      expect(decoded.revision, 2);
      expect(decoded.created, date);
      expect(decoded.modules['settings']!.single.data['value'], 'dark');
      expect(decoded.modules['drafts']!.map((r) => r.data['body']), [
        'edited',
        'other',
      ]);
      expect(await File(original['path'] as String).readAsBytes(), before);
      final unchanged = await write(
        bundle({'drafts': []}),
        existing: updated['path'] as String,
        name: 'third.jnext',
      );
      expect(
        (await read(unchanged['path'] as String)).modules['drafts'],
        hasLength(2),
      );
    },
  );

  test(
    'unknown modules are reported and prevent rewriting the old archive',
    () async {
      final original = await write(
        bundle({
          'future_module': [
            const BackupRecord('device', 'a', 'future', {'value': 1}),
          ],
          'settings': [],
        }),
      );
      final decoded = await read(original['path'] as String);
      expect(decoded.unsupported, ['future_module']);
      expect(decoded.modules.keys, ['settings']);
      final digest = await sha256
          .bind(File(original['path'] as String).openRead())
          .first;
      await expectLater(
        write(
          bundle({'settings': []}),
          existing: original['path'] as String,
          name: 'bad.jnext',
        ),
        throwsA(isA<BackupFailure>()),
      );
      expect(
        await sha256.bind(File(original['path'] as String).openRead()).first,
        digest,
      );
    },
  );

  test(
    'duplicate and traversal entries are rejected before archive decoding',
    () async {
      for (final paths in [
        ['manifest.json', 'manifest.json'],
        ['../outside.json'],
      ]) {
        final file = '${dir.path}/${paths.length}.jnext';
        final out = OutputFileStream(file),
            encoder = ZipEncoder(streamed: true);
        encoder.startEncode(out);
        for (final path in paths) {
          encoder.add(ArchiveFile.string(path, '{}'));
        }
        encoder.endEncode();
        out.closeSync();
        await expectLater(read(file), throwsA(isA<BackupFailure>()));
      }
      expect(await File('${dir.parent.path}/outside.json').exists(), isFalse);
    },
  );

  test(
    'partial and unsupported required format never masquerade as complete',
    () async {
      final original = await write(
        bundle({'settings': []}, omissions: ['1 个原文件不可读取']),
      );
      expect((await read(original['path'] as String)).partial, isTrue);
      final input = InputFileStream(original['path'] as String),
          output = OutputFileStream('${dir.path}/future.jnext');
      final encoder = ZipEncoder(streamed: true)..startEncode(output);
      try {
        for (final f in ZipDecoder().decodeStream(input)) {
          if (f.name == 'manifest.json') {
            final j =
                jsonDecode(utf8.decode(f.readBytes()!)) as Map<String, dynamic>;
            j['requiredFeatures'] = ['future-encryption'];
            encoder.add(ArchiveFile.string(f.name, jsonEncode(j)));
          } else {
            encoder.add(ArchiveFile.bytes(f.name, f.readBytes()!));
          }
        }
        encoder.endEncode();
      } finally {
        input.closeSync();
        output.closeSync();
      }
      await expectLater(
        read('${dir.path}/future.jnext'),
        throwsA(isA<BackupFailure>()),
      );
    },
  );

  test(
    'quota and cancellation fail without reporting successful output',
    () async {
      final original = await write(
        bundle({
          'settings': [
            const BackupRecord('device', 'theme', 'preference', {
              'value': 'dark',
            }),
          ],
        }),
      );
      await expectLater(
        read(original['path'] as String, limit: 10),
        throwsA(isA<BackupFailure>()),
      );
      final cancel = await File('${dir.path}/cancel').writeAsString('cancel');
      await expectLater(
        read(original['path'] as String, cancel: cancel.path),
        throwsA(isA<BackupFailure>()),
      );
    },
  );
}
