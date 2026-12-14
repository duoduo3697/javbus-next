import '../../shared/data/catalog.dart';
import '../../shared/data/movie_identity.dart';

/// Uses the number only for presentation; account IDs and writes stay separate.
Map<String, List<CatalogItem>> groupFavoriteMovies(
  Iterable<CatalogItem> items,
) {
  final result = <String, List<CatalogItem>>{};
  for (final item in items) {
    final code = normalizeMovieCode(item.movieCode ?? '');
    final key = code.isEmpty ? item.id : code;
    (result[key] ??= []).add(item);
  }
  return result;
}
