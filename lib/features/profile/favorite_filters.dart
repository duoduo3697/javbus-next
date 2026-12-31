import '../../shared/data/catalog.dart';
import 'favorite_playlists.dart';

/// Uses the number only for presentation; account IDs and writes stay separate.
Map<String, List<CatalogItem>> groupFavoriteMovies(
  Iterable<CatalogItem> items,
) {
  final result = <String, List<CatalogItem>>{};
  for (final item in items) {
    final key = favoriteMovieKey(item);
    (result[key] ??= []).add(item);
  }
  return result;
}

String favoriteSearchKey(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');

bool matchesFavorite(CatalogItem item, String term) {
  if (favoriteSearchKey(item.displayTitle).contains(term)) return true;
  if (item.kind == ContentKind.actress) {
    return favoriteSearchKey(item.actressInfo?.fields['别名'] ?? '')
        .contains(term);
  }
  if (item.kind != ContentKind.movie) return false;
  final info = item.movieInfo;
  return [
    item.movieCode ?? '',
    ...?info?.performers,
    ...?info?.actresses.map((a) => a.displayTitle),
  ].any((s) => favoriteSearchKey(s).contains(term));
}
