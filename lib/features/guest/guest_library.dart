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
  const GuestCatalog(this.films, this.people, this.collections);
  final List<GuestFilm> films;
  final Map<String, GuestPerson> people;
  final List<GuestCollection> collections;

  static Future<GuestCatalog> load() async =>
      parse(await rootBundle.loadString('assets/guest/catalog.json'));

  static GuestCatalog parse(String text) {
    final data = jsonDecode(text) as Map<String, dynamic>;
    final people = <String, GuestPerson>{};
    for (final raw in data['people'] as List) {
      final p = raw as Map<String, dynamic>;
      final id = p['id'] as String;
      if (!RegExp(r'^Q\d+$').hasMatch(id) || people.containsKey(id)) {
        throw const FormatException('Invalid person identity');
      }
      people[id] = GuestPerson(id, p['name'] as String);
    }
    final ids = <String>{};
    final films = <GuestFilm>[];
    for (final raw in data['films'] as List) {
      final f = raw as Map<String, dynamic>;
      final id = f['id'] as String;
      final directors = List<String>.from(f['directors'] as List);
      final cast = List<String>.from(f['cast'] as List);
      if (!RegExp(r'^Q\d+$').hasMatch(id) ||
          !ids.add(id) ||
          [...directors, ...cast].any((id) => !people.containsKey(id))) {
        throw const FormatException('Invalid film identity');
      }
      films.add(
        GuestFilm(
          id: id,
          title: f['title'] as String,
          originalTitle: f['originalTitle'] as String,
          year: f['year'] as int,
          genres: List<String>.from(f['genres'] as List),
          directors: directors,
          cast: cast,
          description: f['description'] as String,
          coverSource: f['coverSource'] as String,
          coverLicense: f['coverLicense'] as String,
          coverCredit: f['coverCredit'] as String,
          coverLicenseUrl: f['coverLicenseUrl'] as String,
        ),
      );
    }
    final collections = <GuestCollection>[];
    for (final raw in data['collections'] as List) {
      final c = raw as Map<String, dynamic>;
      final films = List<String>.from(c['films'] as List);
      if (films.isEmpty || films.any((id) => !ids.contains(id))) {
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
    return GuestCatalog(films, people, collections);
  }

  GuestFilm? film(String id) => films.where((f) => f.id == id).firstOrNull;
  List<String> get genres =>
      (films.expand((f) => f.genres).toSet().toList()..sort());
  List<GuestFilm> search(String query) {
    final keyword = query.trim().toLowerCase();
    if (keyword.isEmpty) return films;
    return films.where((f) {
      final names = [...f.cast, ...f.directors].map((id) => people[id]!.name);
      return [
        f.title,
        f.originalTitle,
        '${f.year}',
        ...f.genres,
        ...names,
      ].any((s) => s.toLowerCase().contains(keyword));
    }).toList();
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
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    if (loading) return;
    loading = true;
    error = null;
    _notify();
    try {
      final next = await loader();
      final rows = await store.records(recordPrefix);
      final entries = {
        for (final row in rows.entries)
          row.key.substring(recordPrefix.length): GuestEntry.parse(row.value),
      };
      final visited = await store.history(historyKind);
      historyTimes = await store.historyTimes(historyKind);
      final favorites = await store.records('cinema/favorite/');
      if (favorites.values.any((value) => value != 'true')) {
        throw const FormatException('Invalid local favorite');
      }
      if (_disposed) return;
      catalog = next;
      _entries = entries;
      history = visited;
      savedPeople = favorites.keys
          .where((key) => key.startsWith('cinema/favorite/person/'))
          .map((key) => key.substring('cinema/favorite/person/'.length))
          .toSet();
      savedCollections = favorites.keys
          .where((key) => key.startsWith('cinema/favorite/collection/'))
          .map((key) => key.substring('cinema/favorite/collection/'.length))
          .toSet();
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
