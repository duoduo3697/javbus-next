import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/movie_sources.dart';

CatalogItem record(
  String id, {
  String code = 'DEMO-001',
  MovieSource source = MovieSource.regular,
}) => CatalogItem(
  id: id,
  kind: ContentKind.movie,
  title: id,
  subtitle: '',
  body: '',
  movieCode: code,
  movieSource: source,
);
void main() {
  test('source choices preserve original records and require the same identity and category', () {
    final bus = record('javbus:movie:a'),
        db = record('javdb:movie:b', code: 'demo-001');
    final sources = MovieSources([
      bus,
      db,
      record('javdb:movie:other', code: 'OTHER-001'),
      record('javdb:movie:anime', source: MovieSource.anime),
    ]);
    expect(sources.forItem(bus, supplement: true), [bus, db]);
    expect(sources.forItem(db, supplement: true), [db, bus]);
    expect(sources.forItem(bus, supplement: false), isEmpty);
    expect(
      sources.forItem(record('javbus:movie:a', code: ''), supplement: true),
      isEmpty,
    );
  });
  test(
    'ambiguous same-site records cannot offer an unverified source switch',
    () {
      final bus = record('javbus:movie:a');
      expect(
        MovieSources([bus, record('javdb:movie:b'), record('javdb:movie:c')])
            .forItem(bus, supplement: true),
        isEmpty,
      );
    },
  );
}
