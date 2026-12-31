import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/guest/guest_library.dart';

import 'support.dart';

class _GuestReadStore extends MemoryStore {
  final reads = <String>[];

  @override
  Future<Map<String, String>> records(String prefix) {
    reads.add('records/$prefix');
    return super.records(prefix);
  }

  @override
  Future<List<String>> history(String kind) {
    reads.add('ids/$kind');
    return super.history(kind);
  }

  @override
  Future<Map<String, DateTime>> historyTimes(String kind) {
    reads.add('times/$kind');
    return super.historyTimes(kind);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late GuestCatalog catalog;
  setUpAll(() async {
    catalog = await GuestCatalog.load();
  });

  test(
    'bundled catalog has 50 real-source films and bounded, attributed covers',
    () async {
      expect(catalog.films.length, 50);
      expect(catalog.people.length, greaterThan(100));
      expect(catalog.collections.length, 6);
      var bytes = 0;
      for (final f in catalog.films) {
        expect(f.year, inInclusiveRange(1890, 2026));
        expect(
          f.coverSource,
          startsWith('https://commons.wikimedia.org/wiki/'),
        );
        expect(f.coverLicense, isNotEmpty);
        expect(f.coverCredit, isNotEmpty);
        final image = File(f.poster);
        expect(image.existsSync(), isTrue);
        expect(image.lengthSync(), lessThanOrEqualTo(20000));
        final buffer = await ui.ImmutableBuffer.fromUint8List(
          image.readAsBytesSync(),
        );
        try {
          final size = await ui.ImageDescriptor.encoded(buffer);
          try {
            expect(size.width, lessThanOrEqualTo(320), reason: f.poster);
            expect(size.height, lessThanOrEqualTo(480), reason: f.poster);
          } finally {
            size.dispose();
          }
        } finally {
          buffer.dispose();
        }
        bytes += image.lengthSync();
        expect(
          [...f.directors, ...f.cast].every(catalog.people.containsKey),
          isTrue,
        );
      }
      expect(bytes, lessThanOrEqualTo(1000000));
      expect(File('assets/guest/catalog.json').lengthSync(), lessThan(300000));
    },
  );

  test(
    'guest lookups retain catalog order and separate cast from directing',
    () {
      for (final film in catalog.films) {
        expect(catalog.film(film.id), same(film));
      }
      expect(catalog.film('unknown'), isNull);
      final actors = catalog.films.expand((f) => f.cast).toSet().toList()
        ..sort(
          (a, b) => catalog.people[a]!.name.compareTo(catalog.people[b]!.name),
        );
      expect(catalog.actors, [
        for (final id in actors)
          (
            catalog.people[id]!,
            catalog.films.where((f) => f.cast.contains(id)).length,
          ),
      ]);
      for (final id in [...catalog.people.keys, 'unknown']) {
        expect(
          catalog.filmsForPerson(id),
          catalog.films.where(
            (f) => f.cast.contains(id) || f.directors.contains(id),
          ),
        );
      }
      expect(catalog.actors, same(catalog.actors));
      expect(
        catalog.genres,
        catalog.films.expand((f) => f.genres).toSet().toList()..sort(),
      );
      expect(() => catalog.films.first.cast.clear(), throwsUnsupportedError);
      expect(
        () => catalog.filmsForPerson(actors.first).clear(),
        throwsUnsupportedError,
      );
    },
  );

  test('duplicate credits count once and invalid references still fail', () {
    final data =
        jsonDecode(File('assets/guest/catalog.json').readAsStringSync()) as Map;
    final films = data['films'] as List;
    final first = films.first as Map;
    final id = catalog.people.keys.first;
    first['cast'] = [id, id];
    first['directors'] = [id];
    final updated = GuestCatalog.parse(jsonEncode(data));
    expect(
      updated.actors.singleWhere((row) => row.$1.id == id).$2,
      updated.films.where((f) => f.cast.contains(id)).length,
    );
    expect(
      updated.filmsForPerson(id).where((f) => f == updated.films.first),
      hasLength(1),
    );
    films.add(first);
    expect(() => GuestCatalog.parse(jsonEncode(data)), throwsFormatException);
    films.removeLast();
    final collection = (data['collections'] as List).first as Map;
    collection['films'] = ['Q999999999999'];
    expect(() => GuestCatalog.parse(jsonEncode(data)), throwsFormatException);
  });

  test('successive searches match individual fields in the original order', () {
    expect(catalog.search('  '), same(catalog.films));
    for (final query in [
      'b',
      ' BiG ',
      '大雄兔',
      '动画',
      '1921',
      '卓别林',
      '大雄兔 Big Buck',
      'b',
    ]) {
      final keyword = query.trim().toLowerCase();
      expect(
        catalog.search(query),
        catalog.films.where((film) {
          final fields = [
            film.title,
            film.originalTitle,
            '${film.year}',
            ...film.genres,
            for (final id in [...film.cast, ...film.directors])
              catalog.people[id]!.name,
          ];
          return fields.any((s) => s.toLowerCase().contains(keyword));
        }),
        reason: query,
      );
    }
  });

  test('search resolves movie names, people and genres without a website', () {
    final film = catalog.films.firstWhere((f) => f.title == '寻子遇仙记');
    expect(catalog.search('寻子遇仙记'), contains(film));
    expect(catalog.search(film.originalTitle.toUpperCase()), contains(film));
    expect(
      catalog.search(catalog.people[film.cast.first]!.name),
      contains(film),
    );
    expect(catalog.search('动画').every((f) => f.genres.contains('动画')), isTrue);
    expect(catalog.search('不存在的虚构影片 xyz'), isEmpty);
  });

  test('local changes are serialized, persist, and preserve legacy account records', () async {
    final store = MemoryStore();
    store.saved.add('javbus:movie:legacy');
    store.savedFor('javbus:user:42').add('javbus:actress:legacy');
    store.values['daily-login/account/date'] = 'retained';
    store.drafts['javbus:user:42:draft'] = 'retained';
    store.histories['movie'] = ['javbus:movie:legacy'];
    final library = GuestLibrary(store, loader: () async => catalog);
    await library.load();
    final film = catalog.films.first;
    await Future.wait([
      library.toggleFavorite(film.id),
      library.rate(film.id, 4),
      library.saveNote(film.id, '一段自己的笔记'),
      library.toggleSaved('person', catalog.people.keys.first),
      library.toggleSaved('collection', catalog.collections.first.id),
    ]);
    await library.visit(film.id);
    final restored = GuestLibrary(store, loader: () async => catalog);
    await restored.load();
    expect(restored.entry(film.id).favorite, isTrue);
    expect(restored.entry(film.id).rating, 4);
    expect(restored.entry(film.id).note, '一段自己的笔记');
    expect(restored.savedPeople, {catalog.people.keys.first});
    expect(restored.savedCollections, {catalog.collections.first.id});
    expect(restored.history, [film.id]);
    expect(restored.counts, (favorites: 3, ratings: 1, notes: 1));
    var updates = 0;
    restored.addListener(() => updates++);
    await restored.clearEntries('favorites');
    expect(updates, 1);
    await restored.clearEntries('favorites');
    expect(updates, 1);
    expect(restored.entry(film.id).favorite, isFalse);
    expect(restored.entry(film.id).note, '一段自己的笔记');
    expect(restored.entry(film.id).rating, 4);
    expect(restored.savedPeople, isEmpty);
    expect(restored.savedCollections, isEmpty);
    expect(restored.counts, (favorites: 0, ratings: 1, notes: 1));
    await restored.removeHistory();
    expect(store.saved, {'javbus:movie:legacy'});
    expect(store.savedFor('javbus:user:42'), {'javbus:actress:legacy'});
    expect(store.drafts['javbus:user:42:draft'], 'retained');
    expect(store.values['daily-login/account/date'], 'retained');
    expect(store.histories['movie'], ['javbus:movie:legacy']);
    library.dispose();
    restored.dispose();
  });

  test('guest history and records start alongside the catalog and refresh together', () async {
    final store = _GuestReadStore();
    final first = catalog.films.first.id, second = catalog.films.last.id;
    store.histories[GuestLibrary.historyKind] = [second, first];
    store.histories['movie'] = ['javbus:movie:legacy'];
    store.values['cinema/other/unused'] = 'unrelated';
    store.values['cinema/favorite/person/P1'] = 'true';
    store.values['cinema/favorite/collection/C1'] = 'true';
    final gate = Completer<GuestCatalog>();
    var loads = 0;
    final library = GuestLibrary(
      store,
      loader: () {
        loads++;
        return gate.future;
      },
    );
    addTearDown(library.dispose);
    final opening = library.load();
    await Future<void>.delayed(Duration.zero);
    expect(library.loading, isTrue);
    expect(store.reads, ['records/cinema/', 'times/cinema-movie']);
    expect(library.history, isEmpty);
    await library.load();
    gate.complete(catalog);
    await opening;
    expect(library.history, [second, first]);
    expect(library.historyTimes.keys, [second, first]);
    expect(library.savedPeople, {'P1'});
    expect(library.savedCollections, {'C1'});

    store.histories[GuestLibrary.historyKind] = [first];
    store.values['cinema/favorite/person/P1'] = 'invalid';
    await library.load();
    expect(library.error, isA<FormatException>());
    expect(library.history, [second, first]);
    expect(library.historyTimes.keys, [second, first]);
    expect(library.savedPeople, {'P1'});
    store.values.remove('cinema/favorite/person/P1');
    store.reads.clear();
    await library.load();
    expect(library.error, isNull);
    expect(loads, 1);
    expect(store.reads, ['records/cinema/', 'times/cinema-movie']);
    expect(library.history, [first]);
    expect(library.historyTimes.keys, [first]);
    expect(library.savedPeople, isEmpty);
    expect(library.savedCollections, {'C1'});
  });

  test(
    'a failed catalog load can be retried without publishing partial data',
    () async {
      final store = MemoryStore();
      store.histories[GuestLibrary.historyKind] = [catalog.films.first.id];
      var fail = true;
      final library = GuestLibrary(
        store,
        loader: () async {
          if (fail) throw StateError('catalog not ready');
          return catalog;
        },
      );
      addTearDown(library.dispose);
      await library.load();
      expect(library.error, isNotNull);
      expect(library.catalog, isNull);
      expect(library.historyTimes, isEmpty);
      fail = false;
      await library.load();
      expect(library.catalog, same(catalog));
      expect(library.error, isNull);
      expect(library.history, [catalog.films.first.id]);
    },
  );

  test('counts ignore missing films and follow restored entries', () async {
    final store = MemoryStore();
    final library = GuestLibrary(store, loader: () async => catalog);
    addTearDown(library.dispose);
    const entry = GuestEntry(favorite: true, rating: 4, note: '保留');
    final key = '${GuestLibrary.recordPrefix}${catalog.films.last.id}';
    store.values['${GuestLibrary.recordPrefix}unknown'] = jsonEncode(
      entry.toJson(),
    );
    await library.load();
    expect(library.counts, (favorites: 0, ratings: 0, notes: 0));
    store.values[key] = jsonEncode(entry.toJson());
    await library.load();
    expect(library.counts, (favorites: 1, ratings: 1, notes: 1));
    store.values.remove(key);
    await library.load();
    expect(library.counts, (favorites: 0, ratings: 0, notes: 0));
    expect(library.entry('unknown').note, '保留');
  });

  test('failed writes retain the previous rating and note', () async {
    final store = MemoryStore();
    final library = GuestLibrary(store, loader: () async => catalog);
    await library.load();
    final id = catalog.films.first.id;
    await library.saveNote(id, '原笔记');
    store.failWrites = true;
    await expectLater(library.saveNote(id, '未保存的内容'), throwsStateError);
    await expectLater(library.rate(id, 5), throwsStateError);
    expect(library.entry(id).note, '原笔记');
    expect(library.entry(id).rating, 0);
    expect(library.counts, (favorites: 0, ratings: 0, notes: 1));
    store.failWrites = false;
    await library.rate(id, 5);
    expect(library.entry(id).rating, 5);
    library.dispose();
  });

  test('corrupt records report an error without replacing user data', () async {
    final store = MemoryStore();
    final key = '${GuestLibrary.recordPrefix}${catalog.films.first.id}';
    store.values[key] = jsonEncode({
      'favorite': true,
      'rating': 99,
      'note': '保留',
    });
    final library = GuestLibrary(store, loader: () async => catalog);
    await library.load();
    expect(library.error, isA<FormatException>());
    expect(library.catalog, isNull);
    expect(store.values[key], contains('保留'));
    library.dispose();
  });
}
