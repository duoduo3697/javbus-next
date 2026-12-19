import '../../shared/data/catalog.dart';
import '../javdb/browse_filter.dart';

/// Source and zone travel with taxonomy IDs, never with translated names.
class GenreSelection {
  GenreSelection({required this.scope, required Map<String, String> tags})
    : tags = Map.unmodifiable(tags) {
    if (!const ['bus', 'db:0', 'db:3'].contains(scope) ||
        tags.length > 200 ||
        tags.entries.any(
          (e) =>
              !(scope == 'bus'
                      ? RegExp(r'^[A-Za-z0-9_]{1,64}$')
                      : RegExp(r'^[A-Za-z0-9_-]{1,64}$'))
                  .hasMatch(e.key) ||
              e.value.isEmpty ||
              e.value.length > 120,
        )) {
      throw const FormatException('Invalid classification scope');
    }
  }
  final String scope;
  final Map<String, String> tags;
  bool get isDb => scope.startsWith('db:');
  int get zone => scope == 'db:0' ? 0 : 3;
  String get source => isDb ? 'DB' : 'Bus';
  List<String> get ids => tags.keys.toList()..sort();
  String? get filter => isDb
      ? BrowseFilter(zone: zone, tags: tags).key
      : tags.isEmpty
      ? null
      : 'javbus:genre:${ids.join('-')}';

  GenreSelection withTags(Map<String, String> values) =>
      GenreSelection(scope: scope, tags: values);

  factory GenreSelection.entry(String id, String? name) {
    final parts = id.split(':');
    if (parts.length == 3 && parts[0] == 'javbus' && parts[1] == 'genre') {
      // Old direct genre routes remain readable, including native combinations.
      return GenreSelection(
        scope: 'bus',
        tags: {for (final key in parts[2].split('-')) key: name ?? key},
      );
    }
    if ((parts.length == 3 || parts.length == 4) &&
        parts[0] == 'javdb' &&
        parts[1] == 'genre' &&
        (parts.length == 3 || const ['0', '3'].contains(parts[3]))) {
      return GenreSelection(
        scope: 'db:${parts.length == 3 ? '3' : parts[3]}',
        tags: {parts[2]: name ?? parts[2]},
      );
    }
    throw const CatalogFailure('分类暂不可用');
  }
}
