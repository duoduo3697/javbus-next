import 'catalog.dart';
import 'movie_identity.dart';

/// Ephemeral original search records, carried only through the detail route.
/// No fields, credentials or account writes are combined between sites.
class MovieSources {
  MovieSources(Iterable<CatalogItem> records)
    : records = List.unmodifiable(records);
  final List<CatalogItem> records;

  List<CatalogItem> forItem(CatalogItem current, {required bool supplement}) {
    if (!supplement ||
        current.kind != ContentKind.movie ||
        isRemovedOnlineContent(current)) {
      return [];
    }
    final code = normalizeMovieCode(
      current.movieCode ?? current.movieInfo?.fields['识别码'] ?? '',
    );
    if (code.isEmpty) return [];
    final found = <String, CatalogItem>{};
    for (final record in [current, ...records]) {
      if (record.kind != ContentKind.movie ||
          isRemovedOnlineContent(record) ||
          (!record.isRemoteMovie && !record.id.startsWith('javdb:movie:')) ||
          record.resolvedMovieSource != current.resolvedMovieSource ||
          normalizeMovieCode(record.movieCode ?? '') != code) {
        continue;
      }
      found.putIfAbsent(record.id, () => record);
    }
    // An ambiguous same-site identity must not offer an unverified switch.
    final sites = found.keys.map((id) => id.split(':').first).toList();
    if (sites.toSet().length != sites.length) return [];
    return found.values.toList();
  }
}
