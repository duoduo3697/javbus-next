import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/local_backup_store.dart';
import 'package:jnext/shared/data/local_store.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SqliteLocalStore store;
  var calls = 0, changes = 0;
  var failDelete = false;
  setUp(() async {
    calls = changes = 0;
    failDelete = false;
    String? openedPath;
    // Run the SQL emitted by the real plugin, including BEGIN and ROLLBACK.
    const channel = MethodChannel('com.tekartik.sqflite');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final original = databaseFactoryOrNull;
    final process = await Process.start(
      Platform.isWindows ? 'python' : 'python3',
      ['test/support/backup_sqlite.py'],
    );
    final replies = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final errors = process.stderr.transform(utf8.decoder).join();
    SqflitePlugin.registerWith();
    addTearDown(() async {
      // sqflite shares open handles by path. The next Python process has
      // a new empty database and must run the schema setup again.
      if (openedPath != null) await (await openDatabase(openedPath!)).close();
      messenger.setMockMethodCallHandler(channel, null);
      databaseFactoryOrNull = original;
      await process.stdin.close();
      await replies.cancel();
      expect(await process.exitCode, 0, reason: await errors);
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDatabasesPath') return '/fixture';
      if (call.method == 'openDatabase') {
        openedPath = call.arguments['path'] as String;
        return {'id': 1};
      }
      if (call.method == 'closeDatabase') return null;
      if (call.method != 'execute') calls++;
      if (failDelete && call.method == 'update') {
        throw StateError('simulated eviction failure');
      }
      process.stdin.writeln(jsonEncode([call.method, call.arguments]));
      if (!await replies.moveNext()) throw StateError(await errors);
      final reply = jsonDecode(replies.current);
      if (reply['error'] != null) throw StateError(reply['error']);
      changes = reply['changes'] as int;
      return reply['value'];
    });
    store = SqliteLocalStore();
    await store.backupSnapshot();
  });

  test(
    'revisits advance history without rewriting identical summaries',
    () async {
      const id = 'javbus:post:101';
      const key = 'catalog-summary/$id';
      CatalogItem post(String title, {String subtitle = '虚构作者'}) => CatalogItem(
        id: id,
        kind: ContentKind.post,
        title: title,
        subtitle: subtitle,
        body: '',
      );
      await store.visit(id, 'post', summary: post('旧标题'));
      final first = (await store.historyTimes('post'))[id]!;
      await store.visit('javbus:post:102', 'post');
      final before = changes;
      calls = 0;
      await store.visit(id, 'post', summary: post('旧标题'));
      expect(calls, 1);
      expect(changes - before, 1);
      expect(await store.history('post'), [id, 'javbus:post:102']);
      expect((await store.historyTimes('post'))[id]!.isAfter(first), isTrue);
      await store.visit(id, 'post', summary: post('新标题'));
      expect(changes - before, 3);
      final rich = await store.readRecord(key);
      expect(jsonDecode(rich!)['title'], '新标题');
      await store.visit(id, 'post', summary: post('占位', subtitle: '站内帖子收藏'));
      expect(await store.readRecord(key), rich);
      await store.removeHistory('post', id: id);
      expect(await store.readRecord(key), isNull);
      await store.visit(id, 'post', summary: post('新标题'));
      expect(await store.readRecord(key), rich);
    },
  );

  test(
    'visiting after restore trims equal times and rolls back failed eviction',
    () async {
      String post(int n) => 'javbus:post:$n';
      final ids = [for (var i = 1; i <= 502; i++) post(i)];
      await store.mergeBackup(
        LocalBackupSnapshot(
          history: {
            'post': {for (final id in ids) id: 1},
            'movie': {'javbus:movie:abc': 1},
            'cinema-movie': {'guest': 1},
          },
          favorites: {
            'other': {post(1)},
          },
          records: {
            for (final id in ids.take(4)) 'forum-reading/$id': 'position',
            for (final id in ids.take(4)) 'catalog-summary/$id': 'summary',
          },
        ),
      );
      expect(await store.history('post'), ids.reversed.take(500));
      expect((await store.historyTimes('post')).keys, ids.reversed.take(500));
      final newest = CatalogItem(
        id: post(503),
        kind: ContentKind.post,
        title: '新帖',
        subtitle: '',
        body: '',
      );
      failDelete = true;
      await expectLater(
        store.visit(newest.id, 'post', summary: newest),
        throwsA(isA<PlatformException>()),
      );
      failDelete = false;
      final unchanged = await store.backupSnapshot();
      expect(unchanged.history['post']!.length, 502);
      expect(unchanged.records['catalog-summary/${newest.id}'], isNull);
      await store.visit(newest.id, 'post', summary: newest);
      final trimmed = await store.backupSnapshot();
      expect(trimmed.history['post']!.length, 500);
      expect(await store.history('post'), [
        newest.id,
        ...ids.reversed.take(499),
      ]);
      expect(trimmed.history['movie'], {'javbus:movie:abc': 1});
      expect(trimmed.history['cinema-movie'], {'guest': 1});
      expect(trimmed.records['catalog-summary/${post(1)}'], 'summary');
      expect(trimmed.records['catalog-summary/${post(2)}'], isNull);
      for (final id in ids.take(3)) {
        expect(trimmed.records['forum-reading/$id'], isNull);
      }
      expect(trimmed.records['forum-reading/${post(4)}'], 'position');
      await store.visit(post(4), 'post');
      expect((await store.history('post')).first, post(4));
      expect(await store.readRecord('forum-reading/${post(4)}'), 'position');
    },
  );

  test(
    'restore batches preserve conflicts, account boundaries and rollback',
    () async {
      const key = "draft/%_中文'😀";
      final input = LocalBackupSnapshot(
        records: {for (var i = 0; i < 1000; i++) 'k$i': 'r$i'},
        drafts: {key: '草稿', for (var i = 1; i < 1000; i++) 'draft$i': 'text$i'},
        favorites: {
          'one': {for (var i = 0; i < 1000; i++) 'movie$i'},
        },
        history: {
          'movie': {for (var i = 0; i < 1000; i++) 'movie$i': i + 1},
        },
      );
      calls = 0;
      final added = await store.mergeBackup(input);
      final initialCalls = calls;
      expect((added.added, added.duplicates, added.conflicts), (4000, 0, 0));
      calls = 0;
      final repeated = await store.mergeBackup(input);
      expect(
        (repeated.added, repeated.duplicates, repeated.conflicts),
        (0, 4000, 0),
      );
      expect((initialCalls, calls), (24, 12));

      LocalBackupSnapshot changes(bool preferBackup) => LocalBackupSnapshot(
        records: {'k0': 'new', 'k1': 'r1'},
        drafts: {key: 'new draft'},
        favorites: const {
          'one': {'movie1'},
          'two': {'movie1'},
        },
        history: const {
          'movie': {'movie1': 10000},
          'post': {'movie1': 77},
        },
        preferBackup: preferBackup,
      );
      final merged = await store.mergeBackup(changes(false));
      expect((merged.added, merged.duplicates, merged.conflicts), (2, 3, 2));
      final kept = await store.backupSnapshot();
      expect(kept.records['k0'], 'r0');
      expect(kept.drafts[key], '草稿');
      expect(kept.favorites['two'], {'movie1'});
      expect(kept.history['movie']!['movie1'], 2);
      expect(kept.history['post']!['movie1'], 77);
      final replaced = await store.mergeBackup(changes(true));
      expect(
        (replaced.added, replaced.duplicates, replaced.conflicts),
        (0, 5, 2),
      );
      expect(await store.readRecord('k0'), 'new');
      expect(await store.readDraft(key), 'new draft');

      final compare = await store.mergeBackup(
        const LocalBackupSnapshot(
          replacements: {
            'index': (before: null, after: 'first'),
            'k0': (before: 'new', after: 'updated'),
          },
          records: {'k0': 'updated'},
        ),
      );
      expect((compare.added, compare.duplicates, compare.conflicts), (0, 1, 0));
      await expectLater(
        store.mergeBackup(
          LocalBackupSnapshot(
            replacements: {
              for (var i = 0; i < 500; i++)
                'k${i + 1}': (before: 'r${i + 1}', after: 'changed'),
              'index': (before: null, after: 'stale'),
            },
          ),
        ),
        throwsStateError,
      );
      expect(await store.readRecord('k1'), 'r1');
      expect(await store.readRecord('index'), 'first');
      await expectLater(
        store.mergeBackup(
          const LocalBackupSnapshot(
            replacements: {'missing': (before: 'old', after: 'stale')},
          ),
        ),
        throwsStateError,
      );
      expect(await store.readRecord('missing'), isNull);
      await expectLater(
        store.mergeBackup(
          const LocalBackupSnapshot(
            replacements: {'index': (before: 'other', after: 'stale')},
          ),
        ),
        throwsStateError,
      );
      expect(await store.readRecord('index'), 'first');

      final large = '大' * 270000;
      calls = 0;
      await store.mergeBackup(
        LocalBackupSnapshot(
          records: {'before-large': 'a', 'large': large, 'after-large': 'b'},
        ),
      );
      expect(calls, 6); // Three independent comparisons and writes.
      expect(await store.readRecord('large'), large);
    },
  );
}
