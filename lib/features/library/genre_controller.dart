import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/cache_snapshots.dart';

class GenreController extends ChangeNotifier {
  GenreController(this.repository);
  final CatalogRepository repository;
  List<CatalogGenre> items = [];
  bool loading = false;
  Object? error;
  int _generation = 0;
  bool _disposed = false;

  Future<void> refresh({bool force = false}) async {
    if (_disposed) return;
    final generation = ++_generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final result = force && repository is CatalogSnapshots
          ? await (repository as CatalogSnapshots).refreshGenres()
          : await repository.fetchGenres();
      if (_disposed || generation != _generation) return;
      items = result;
    } catch (failure) {
      if (_disposed || generation != _generation) return;
      error = failure;
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
