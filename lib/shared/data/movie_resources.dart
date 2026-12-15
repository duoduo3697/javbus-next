import 'catalog.dart';
import 'magnet_link.dart';

/// Same torrent, one row. Retain the first complete source record, without
/// inventing size/quality metadata or rebuilding its original magnet URI.
List<MovieResource> uniqueMovieResources(Iterable<MovieResource> values) {
  final found = <String, MovieResource>{};
  for (final value in values) {
    final key = magnetIdentity(value.magnet) ?? 'uri:${value.magnet}';
    found.putIfAbsent(key, () => value);
  }
  return found.values.toList();
}
