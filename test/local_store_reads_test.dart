import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/local_store.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SQLite reads bind exact keys, split large sets and bound namespaces',
    () async {
      const channel = MethodChannel('com.tekartik.sqflite');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final originalFactory = databaseFactoryOrNull;
      SqflitePlugin.registerWith();
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        databaseFactoryOrNull = originalFactory;
      });

      // Capture the actual SQL and bound arguments produced by sqflite.
      final queries = <({String sql, List<String> args})>[];
      final writes = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return '/fixture';
          case 'openDatabase':
            return {'id': 1};
          case 'execute':
            return null;
          case 'batch':
            writes.addAll((call.arguments['operations'] as List).cast<Map>());
            return null;
          case 'insert':
          case 'update':
            writes.add(call.arguments as Map);
            return 1;
          case 'query':
            final sql = call.arguments['sql'] as String;
            if (sql.toLowerCase().contains('user_version')) {
              return [
                {'user_version': 3},
              ];
            }
            final args = List<String>.from(call.arguments['arguments'] as List);
            queries.add((sql: sql, args: args));
            return [
              for (final key in args) {'key': key, 'data': 'value/$key'},
            ];
          default:
            throw StateError(call.method);
        }
      });

      final store = SqliteLocalStore();
      expect(await store.readRecords([]), isEmpty);
      expect(queries, isEmpty);
      const key = "local-media/progress/有空格 '_%";
      expect(await store.readRecord(key), 'value/$key');
      expect(queries.single.sql, contains('key = ?'));
      expect(queries.single.args, [key]);

      queries.clear();
      final keys = [for (var i = 0; i < 1850; i++) 'catalog-summary/$i'];
      final saved = await store.readRecords([...keys, keys.first]);
      expect(saved.length, keys.length);
      expect(saved[keys.last], 'value/${keys.last}');
      expect(queries.expand((q) => q.args), keys);
      for (final query in queries) {
        expect(query.args.length, lessThanOrEqualTo(999));
        expect('?'.allMatches(query.sql).length, query.args.length);
      }
      expect(queries.length, lessThan(5));

      queries.clear();
      await store.records('favorite-action/javbus:user:1/');
      await store.listDrafts('javbus:user:1:');
      expect(queries.first.args, [
        'favorite-action/javbus:user:1/',
        'favorite-action/javbus:user:10',
      ]);
      expect(queries.last.args, ['javbus:user:1:', 'javbus:user:1;']);
      for (final query in queries) {
        expect(query.sql, contains('key >= ? AND key < ?'));
      }

      const owner = 'javbus:user:42', id = 'javbus:post:123';
      const item = CatalogItem(
        id: id,
        kind: ContentKind.post,
        title: '示例',
        authorId: '42',
        authorAvatarUrl: 'https://images.example.test/42.jpg',
        tags: ['浏览 123'],
        subtitle: '',
        body: '',
      );
      final favoriteKey = PostFavoriteId.key(owner, id);
      await store.replaceFavorites(
        ContentKind.post,
        [item],
        owner: owner,
        postFavoriteIds: {id: '9909'},
      );
      final summary = writes
          .map((op) => op['arguments'] as List)
          .singleWhere((args) => args.first == 'catalog-summary/$id');
      final record = jsonDecode(summary.last as String);
      expect(record['views'], '123');
      expect(record['authorId'], '42');
      expect(record['authorAvatarUrl'], item.authorAvatarUrl);
      expect(
        writes
            .where((op) => (op['arguments'] as List).contains(favoriteKey))
            .single['arguments'],
        [favoriteKey, PostFavoriteId.encode(owner, id, '9909')],
      );
      expect(
        writes.any(
          (op) => (op['arguments'] as List).contains(
            'post-favorite-id/$owner/javbus:post;',
          ),
        ),
        isTrue,
      );
      writes.clear();
      await store.setFavorite(id, false, owner: owner);
      expect(
        writes
            .where((op) => (op['arguments'] as List).contains(favoriteKey))
            .single['arguments'],
        ['favorite-time/$owner/$id', favoriteKey],
      );
      expect(writes.last['arguments'], [id]);
      writes.clear();
      await store.observeFavorites(
        owner,
        {for (var i = 0; i < 5; i++) 'javbus:movie:$i': false, id: true},
        {id: item},
      );
      final cleanups = writes.where(
        (op) => (op['sql'] as String).contains('SELECT id FROM favorites'),
      );
      expect(cleanups.single['arguments'], [
        for (var i = 0; i < 5; i++) 'javbus:movie:$i',
      ]);
      expect(
        writes.any((op) => (op['arguments'] as List).contains(favoriteKey)),
        isFalse,
      );
      writes.clear();
      final ids = List.generate(500, (i) => 'javbus:post:$i');
      await store.removeHistories('post', ids);
      expect(writes, hasLength(3));
      expect(writes[0]['arguments'], ['post', ...ids]);
      expect(writes[1]['arguments'], [
        for (final id in ids) 'forum-reading/$id',
      ]);
      expect(writes[2]['arguments'], ids);
      expect(writes[2]['sql'], contains('SELECT id FROM favorites'));
      writes.clear();
      await store.removeHistories('movie', []);
      await store.observeFavorites(owner, {}, {});
      expect(writes, isEmpty);
      final many = List.generate(1001, (i) => "javbus:movie:'_%$i");
      await store.removeHistories('movie', many);
      final batches = cleanups.toList();
      expect(batches, hasLength(3));
      expect(batches.expand((op) => op['arguments'] as List), many);
      for (final op in batches) {
        final sql = op['sql'] as String;
        final args = op['arguments'] as List;
        expect(args.length, lessThanOrEqualTo(500));
        expect('?'.allMatches(sql), hasLength(args.length));
        expect(sql, isNot(contains('javbus:movie:')));
      }
      writes.clear();
      await store.setFavorite(
        id,
        true,
        owner: owner,
        summary: item,
        postFavoriteId: '9910',
      );
      expect(
        writes
            .where((op) => (op['arguments'] as List).contains(favoriteKey))
            .single['arguments'],
        [favoriteKey, PostFavoriteId.encode(owner, id, '9910')],
      );
    },
  );
}
