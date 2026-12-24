import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/guest/guest_library.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late GuestCatalog catalog;
  setUpAll(() async {
    catalog = await GuestCatalog.load();
  });

  test(
    'bundled catalog has 50 real-source films and bounded, attributed covers',
    () {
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
    await restored.removeHistory();
    expect(store.saved, {'javbus:movie:legacy'});
    expect(store.savedFor('javbus:user:42'), {'javbus:actress:legacy'});
    expect(store.drafts['javbus:user:42:draft'], 'retained');
    expect(store.values['daily-login/account/date'], 'retained');
    expect(store.histories['movie'], ['javbus:movie:legacy']);
    library.dispose();
    restored.dispose();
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
