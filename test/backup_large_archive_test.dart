import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/backup/backup_archive.dart';
import 'package:jnext/features/backup/backup_models.dart';

void main() {
  test(
    'ZIP64 streams a file larger than 4 GiB and validates the raw media',
    () async {
      final root = await Directory.systemTemp.createTemp('jnext-backup-zip64-');
      try {
        final source = File('${root.path}/large.mp4'),
            handle = await File('${root.path}/large.mp4')
                .open(mode: FileMode.write);
        const size = 0x100000000 + 257;
        await handle.truncate(size);
        await handle.close();
        final hash = (await sha256.bind(source.openRead()).first).toString(),
            media = 'media/videos/$hash.mp4';
        const date = '2026-12-22T04:00:00.000Z';
        final result = await runBackupArchive<Map<String, dynamic>>({
          'action': 'write',
          'bundle': BackupBundle(
            id: 'zip64-fixture',
            created: date,
            updated: date,
            modules: {
              'local_media': [
                BackupRecord('device', 'large', 'video', {
                  'fileId': hash,
                  'mediaPath': media,
                }),
              ],
            },
          ),
          'media': {media: source.path},
          'output': '${root.path}/large.jnext',
          'quota': size + 16 * 1024 * 1024,
          'appVersion': 'test',
        });
        expect(
          await File(result['path'] as String).length(),
          greaterThan(0xffffffff),
        );
        final restored = await runBackupArchive<BackupBundle>({
          'path': result['path'],
          'quota': size + 16 * 1024 * 1024,
        });
        expect(restored.modules['local_media']!.single.data['fileId'], hash);
      } finally {
        await root.delete(recursive: true);
      }
    },
    skip: Platform.environment['JNEXT_LARGE_BACKUP_TEST'] != '1'
        ? 'Run explicitly with JNEXT_LARGE_BACKUP_TEST=1; requires 5 GiB temporary disk.'
        : false,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
