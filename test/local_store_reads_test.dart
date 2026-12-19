import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/local_store.dart';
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
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return '/fixture';
          case 'openDatabase':
            return {'id': 1};
          case 'execute':
            return null;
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
    },
  );
}
