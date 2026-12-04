import 'dart:io';

import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'javbus_test.dart' show page;
import 'support.dart';

class FixtureCatalogRepository extends TestCatalogRepository {
  final items = [
    for (var i = 0; i < 32; i++)
      CatalogItem(
        id: 'javbus:movie:FIXTURE-$i',
        kind: ContentKind.movie,
        title: '日落 $i',
        subtitle: 'FIXTURE-$i',
        body: '',
        pageUrl: 'https://www.javbus.com/FIXTURE-$i',
        movieInfo: const MovieInfo(),
      ),
    ...JavbusParser.actresses(
      page(
        File('test/fixtures/javbus/actresses.html').readAsStringSync(),
        path: '/actresses',
      ),
      0,
    ).items,
    const CatalogItem(
      id: 'javbus:post:100',
      kind: ContentKind.post,
      title: '历史中的帖子',
      subtitle: '',
      body: '',
      pageUrl: 'https://www.javbus.com/forum/forum.php?mod=viewthread&tid=100',
    ),
  ];
  @override
  CatalogItem? find(String id) => items.where((e) => e.id == id).firstOrNull;
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async =>
      ContentPage(items.where((e) => e.kind == query.kind).toList(), null);
  @override
  Future<List<CatalogGenre>> fetchGenres() async => JavbusParser.genres(
    page(
      File('test/fixtures/javbus/genres.html').readAsStringSync(),
      path: '/genre',
    ),
  );
}
