import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import 'genre_selection.dart';

final busGenresProvider = NotifierProvider<BusGenres, GenreSelection>(
  BusGenres.new,
);

/// Device-local browsing scope. Does not change site favorites.
class BusGenres extends Notifier<GenreSelection> {
  static const preferenceKey = 'library.bus.genres';
  @override
  GenreSelection build() {
    try {
      return GenreSelection(
        scope: 'bus',
        tags: Map<String, String>.from(
          jsonDecode(
            ref.read(preferencesProvider).getString(preferenceKey) ?? '{}',
          ) as Map,
        ),
      );
    } on Object {
      return GenreSelection(scope: 'bus', tags: const {});
    }
  }

  Future<void> _pending = Future.value();
  Future<void> select(
    Map<String, String> tags, {
    Future<void> Function()? beforePublish,
  }) {
    final value = GenreSelection(scope: 'bus', tags: tags);
    final operation = _pending.then((_) async {
      final prefs = ref.read(preferencesProvider);
      final previous = jsonEncode(state.tags);
      if (!await prefs.setString(preferenceKey, jsonEncode(value.tags))) {
        throw const CatalogFailure('筛选未保存，请重试');
      }
      try {
        await beforePublish?.call();
      } catch (_) {
        await prefs.setString(preferenceKey, previous);
        rethrow;
      }
      if (ref.mounted) state = value;
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}
