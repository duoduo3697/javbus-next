import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/magnet_link.dart';
import 'package:jnext/shared/data/movie_resources.dart';

void main() {
  test(
    'hex, base32, casing, encoded xt and tracker variants identify one torrent',
    () {
      final zero = '0' * 40;
      final first = 'magnet:?xt=urn:btih:$zero&dn=A&tr=udp%3A%2F%2Fa';
      final second =
          'magnet:?tr=udp%3A%2F%2Fb&xt=urn%3Abtih%3A${'A' * 32}&dn=B';
      expect(magnetIdentity(first), 'btih:$zero');
      expect(magnetIdentity(second), magnetIdentity(first));
      final records = uniqueMovieResources([
        MovieResource(
          name: '原记录',
          magnet: first,
          size: '4 GB',
          tags: const ['字幕'],
        ),
        MovieResource(
          name: '冲突记录',
          magnet: second,
          size: '8 GB',
          tags: const ['高清'],
        ),
      ]);
      expect(records.length, 1);
      expect(records.single.magnet, first);
      expect(records.single.name, '原记录');
      expect(records.single.size, '4 GB');
      expect(records.single.tags, ['字幕']);
    },
  );
  test('different identities, ambiguous identities and invalid values never merge by name', () {
    final a = 'magnet:?xt=urn:btih:${'a' * 40}';
    final b = 'magnet:?xt=urn:btih:${'b' * 40}';
    expect(
      uniqueMovieResources([
        for (final uri in [a, b]) MovieResource(name: '同名资源', magnet: uri),
      ]),
      hasLength(2),
    );
    expect(magnetIdentity('$a&xt=urn:btih:${'b' * 40}'), isNull);
    expect(magnetIdentity('magnet:?xt=bad'), isNull);
    expect(
      magnetIdentity('https://example.test/?xt=urn:btih:${'a' * 40}'),
      isNull,
    );
  });
  test(
    'v2 and hybrid magnets retain separate hash namespaces and original bytes',
    () {
      final v2 = 'magnet:?xt=urn:btmh:1220${'a' * 64}';
      expect(magnetIdentity(v2), 'btmh:1220${'a' * 64}');
      expect(magnetIdentity('$v2&xt=urn:btih:${'b' * 40}'), 'btih:${'b' * 40}');
      expect(
        uniqueMovieResources([
          MovieResource(name: 'v2', magnet: v2),
          MovieResource(name: 'v1', magnet: 'magnet:?xt=urn:btih:${'a' * 40}'),
        ]),
        hasLength(2),
      );
    },
  );
}
