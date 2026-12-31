import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../shared/data/local_store.dart';

class GuestPerson {
  const GuestPerson(this.id, this.name);
  final String id, name;
}

class GuestFilm {
  const GuestFilm({
    required this.id,
    required this.title,
    required this.originalTitle,
    required this.year,
    required this.genres,
    required this.directors,
    required this.cast,
    required this.description,
    required this.coverSource,
    required this.coverLicense,
    required this.coverCredit,
    required this.coverLicenseUrl,
  });
  final String id, title, originalTitle, description;
  final int year;
  final List<String> genres, directors, cast;
  final String coverSource, coverLicense, coverCredit, coverLicenseUrl;
  String get poster => 'assets/guest/posters/$id.webp';
  String get source => 'https://www.wikidata.org/wiki/$id';
}

class GuestCollection {
  const GuestCollection(this.id, this.title, this.description, this.films);
  final String id, title, description;
  final List<String> films;
}

class GuestCatalog {
  GuestCatalog._(this._filmsById, this.people, this.collections)
    : films = List.unmodifiable(_filmsById.values);

  final Map<String, GuestFilm> _filmsById;
  final List<GuestFilm> films;
  final Map<String, GuestPerson> people;
  final List<GuestCollection> collections;

  static Future<GuestCatalog> load() async =>
      parse(await rootBundle.loadString('assets/guest/catalog.json'));

  static GuestCatalog parse(String text) {
    final data = jsonDecode(text) as Map<String, dynamic>;
    final identity = RegExp(r'^Q\d+$');
    final people = <String, GuestPerson>{};
    for (final raw in data['people'] as List) {
      final p = raw as Map<String, dynamic>;
      final id = p['id'] as String;
      if (!identity.hasMatch(id) || people.containsKey(id)) {
        throw const FormatException('Invalid person identity');
      }
      people[id] = GuestPerson(id, p['name'] as String);
    }
    final byId = <String, GuestFilm>{};
    for (final raw in data['films'] as List) {
      final f = raw as Map<String, dynamic>;
      final id = f['id'] as String;
      final directors = List<String>.unmodifiable(f['directors'] as List);
      final cast = List<String>.unmodifiable(f['cast'] as List);
      if (!identity.hasMatch(id) ||
          byId.containsKey(id) ||
          directors.followedBy(cast).any((id) => !people.containsKey(id))) {
        throw const FormatException('Invalid film identity');
      }
      byId[id] = GuestFilm(
        id: id,
        title: f['title'] as String,
        originalTitle: f['originalTitle'] as String,
        year: f['year'] as int,
        genres: List<String>.unmodifiable(f['genres'] as List),
        directors: directors,
        cast: cast,
        description: f['description'] as String,
        coverSource: f['coverSource'] as String,
        coverLicense: f['coverLicense'] as String,
        coverCredit: f['coverCredit'] as String,
        coverLicenseUrl: f['coverLicenseUrl'] as String,
      );
    }
    final collections = <GuestCollection>[];
    for (final raw in data['collections'] as List) {
      final c = raw as Map<String, dynamic>;
      final films = List<String>.unmodifiable(c['films'] as List);
      if (films.isEmpty || films.any((id) => !byId.containsKey(id))) {
        throw const FormatException('Unknown film in collection');
      }
      collections.add(
        GuestCollection(
          c['id'] as String,
          c['title'] as String,
          c['description'] as String,
          films,
        ),
      );
    }
    return GuestCatalog._(
      byId,
      Map.unmodifiable(people),
      List.unmodifiable(collections),
    );
  }

  GuestFilm? film(String id) => _filmsById[id];
  late final List<String> genres = List.unmodifiable(
    films.expand((f) => f.genres).toSet().toList()..sort(),
  );

  late final _credits = _indexCredits();
  List<(GuestPerson, int)> get actors => _credits.actors;
  List<GuestFilm> filmsForPerson(String id) => _credits.works[id] ?? const [];

  // Count acting roles only, but show directed films on person pages too.
  // A film with multiple credits for one person appears only once.
  ({List<(GuestPerson, int)> actors, Map<String, List<GuestFilm>> works})
  _indexCredits() {
    final counts = <String, int>{};
    final works = <String, List<GuestFilm>>{};
    for (final film in films) {
      final ids = film.cast.toSet();
      for (final id in ids) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
      ids.addAll(film.directors);
      for (final id in ids) {
        (works[id] ??= []).add(film);
      }
    }
    final actors = [
      for (final row in counts.entries) (people[row.key]!, row.value),
    ]..sort((a, b) => a.$1.name.compareTo(b.$1.name));
    return (
      actors: List.unmodifiable(actors),
      works: {
        for (final row in works.entries) row.key: List.unmodifiable(row.value),
      },
    );
  }

  // Keep fields separate so a query cannot match across two different names.
  late final _searchFields = [
    for (final f in films)
      [
        f.title,
        f.originalTitle,
        '${f.year}',
        ...f.genres,
        for (final id in f.cast.followedBy(f.directors)) people[id]!.name,
      ].map((s) => s.toLowerCase()).toList(growable: false),
  ];

  List<GuestFilm> search(String query) {
    final keyword = query.trim().toLowerCase();
    if (keyword.isEmpty) return films;
    return [
      for (var i = 0; i < films.length; i++)
        if (_searchFields[i].any((field) => field.contains(keyword))) films[i],
    ];
  }
}

class GuestEntry {
  const GuestEntry({this.favorite = false, this.rating = 0, this.note = ''});
  final bool favorite;
  final int rating;
  final String note;
  bool get empty => !favorite && rating == 0 && note.isEmpty;
  Map<String, dynamic> toJson() => {
    'favorite': favorite,
    'rating': rating,
    'note': note,
  };
  static GuestEntry parse(String text) {
    final data = jsonDecode(text) as Map<String, dynamic>;
    final rating = data['rating'] as int;
    if (rating < 0 || rating > 5) {
      throw const FormatException('Invalid personal rating');
    }
    return GuestEntry(
      favorite: data['favorite'] as bool,
      rating: rating,
      note: data['note'] as String,
    );
  }
}

/// Local cinema records never use website account or legacy guest namespaces.
class GuestLibrary extends ChangeNotifier {
  GuestLibrary(this.store, {Future<GuestCatalog> Function()? loader})
    : loader = loader ?? GuestCatalog.load;
  static const recordPrefix = 'cinema/entry/';
  static const historyKind = 'cinema-movie';
  final LocalStore store;
  final Future<GuestCatalog> Function() loader;
  GuestCatalog? catalog;
  Map<String, GuestEntry> _entries = {};
  Set<String> savedPeople = {}, savedCollections = {};
  List<String> history = [];
  Map<String, DateTime> historyTimes = {};
  Object? error;
  bool loading = false, _disposed = false;
  Future<void> _writes = Future.value();

  GuestEntry entry(String id) => _entries[id] ?? const GuestEntry();

  ({int favorites, int ratings, int notes}) get counts {
    var favorites = savedPeople.length + savedCollections.length;
    var ratings = 0, notes = 0;
    for (final row in _entries.entries) {
      if (catalog?.film(row.key) == null) continue;
      final entry = row.value;
      if (entry.favorite) favorites++;
      if (entry.rating != 0) ratings++;
      if (entry.note.isNotEmpty) notes++;
    }
    return (favorites: favorites, ratings: ratings, notes: notes);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    if (loading) return;
    loading = true;
    error = null;
    _notify();
    try {
      // The bundled catalog and the two local tables are independent.
      // Publish one complete snapshot only after validation succeeds.
      // A local backup restore changes user data, not the bundled catalog.
      final current = catalog;
      final (next, rows, times) = await (
        current == null ? loader() : Future.value(current),
        store.records('cinema/'),
        store.historyTimes(historyKind),
      ).wait;
      if (_disposed) return;
      final entries = <String, GuestEntry>{};
      final people = <String>{}, collections = <String>{};
      const person = 'cinema/favorite/person/';
      const collection = 'cinema/favorite/collection/';
      for (final row in rows.entries) {
        final key = row.key;
        if (key.startsWith(recordPrefix)) {
          entries[key.substring(recordPrefix.length)] = GuestEntry.parse(
            row.value,
          );
        } else if (key.startsWith('cinema/favorite/')) {
          if (row.value != 'true') {
            throw const FormatException('Invalid local favorite');
          }
          if (key.startsWith(person)) {
            people.add(key.substring(person.length));
          } else if (key.startsWith(collection)) {
            collections.add(key.substring(collection.length));
          }
        }
      }
      catalog = next;
      _entries = entries;
      history = times.keys.toList();
      historyTimes = times;
      savedPeople = people;
      savedCollections = collections;
    } catch (e) {
      error = e;
    } finally {
      loading = false;
      _notify();
    }
  }

  Future<void> _change(String id, GuestEntry Function(GuestEntry) update) {
    final result = _writes.then((_) async {
      if (catalog?.film(id) == null) {
        throw ArgumentError('Unknown local film');
      }
      final next = update(entry(id));
      await store.writeRecord(
        '$recordPrefix$id',
        next.empty ? null : jsonEncode(next.toJson()),
      );
      _entries = {..._entries, id: next};
      _notify();
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  Future<void> toggleFavorite(String id) => _change(
    id,
    (old) =>
        GuestEntry(favorite: !old.favorite, rating: old.rating, note: old.note),
  );
  Future<void> rate(String id, int rating) {
    if (rating < 0 || rating > 5) throw ArgumentError.value(rating);
    return _change(
      id,
      (old) =>
          GuestEntry(favorite: old.favorite, rating: rating, note: old.note),
    );
  }

  Future<void> saveNote(String id, String note) => _change(
    id,
    (old) => GuestEntry(
      favorite: old.favorite,
      rating: old.rating,
      note: note.trim(),
    ),
  );

  Future<void> toggleSaved(String kind, String id) {
    if (!(kind == 'person' && catalog?.people.containsKey(id) == true ||
        kind == 'collection' && catalog!.collections.any((c) => c.id == id))) {
      throw ArgumentError('Unknown local favorite');
    }
    final result = _writes.then((_) async {
      final saved = kind == 'person' ? savedPeople : savedCollections;
      final next = !saved.contains(id);
      await store.writeRecord(
        'cinema/favorite/$kind/$id',
        next ? 'true' : null,
      );
      if (next) {
        saved.add(id);
      } else {
        saved.remove(id);
      }
      _notify();
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  Future<void> visit(String id) async {
    if (catalog?.film(id) == null) return;
    await store.visit(id, historyKind);
    historyTimes[id] = DateTime.now();
    history = [id, ...history.where((other) => other != id)].take(500).toList();
    _notify();
  }

  Future<void> removeHistory({String? id}) async {
    await store.removeHistory(historyKind, id: id);
    history = id == null ? [] : history.where((other) => other != id).toList();
    if (id == null) {
      historyTimes.clear();
    } else {
      historyTimes.remove(id);
    }
    _notify();
  }

  Future<void> clearEntries(String kind) {
    final result = _writes.then((_) async {
      final changes = <String, String?>{};
      final updated = <String, GuestEntry>{};
      for (final row in _entries.entries) {
        final old = row.value;
        final next = GuestEntry(
          favorite: kind == 'favorites' ? false : old.favorite,
          rating: kind == 'ratings' ? 0 : old.rating,
          note: kind == 'notes' ? '' : old.note,
        );
        if (next.favorite == old.favorite &&
            next.rating == old.rating &&
            next.note == old.note) {
          continue;
        }
        if (catalog?.film(row.key) == null) continue;
        updated[row.key] = next;
        changes['$recordPrefix${row.key}'] = next.empty
            ? null
            : jsonEncode(next.toJson());
      }
      if (kind == 'favorites') {
        for (final id in savedPeople) {
          changes['cinema/favorite/person/$id'] = null;
        }
        for (final id in savedCollections) {
          changes['cinema/favorite/collection/$id'] = null;
        }
      }
      if (changes.isEmpty) return;
      await store.writeRecords(changes);
      _entries.addAll(updated);
      if (kind == 'favorites') {
        savedPeople.clear();
        savedCollections.clear();
      }
      _notify();
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
