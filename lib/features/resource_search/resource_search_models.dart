import '../../shared/data/catalog.dart';
import '../../shared/data/movie_code.dart';

enum ResourceSite {
  magnet('ØMagnet', 'xn--mag-zna.net'),
  kitty('SoKitty', 'w1.sokitty.me'),
  u9('U9A9', 'u9a9.com'),
  sukebei('Sukebei', 'sukebei.nyaa.si'),
  u3('U3C3', 'u3c3.com');

  const ResourceSite(this.label, this.host);
  final String label, host;
  Uri get origin => Uri.https(host, '/');
  bool accepts(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == host &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;
}

enum ResourceMatch { exact, collection, title }

class ResourceCandidate {
  const ResourceCandidate({
    required this.site,
    required this.id,
    required this.title,
    required this.detail,
    this.magnet,
    this.size,
    this.date,
    this.files = const [],
    this.seeders,
  });
  final ResourceSite site;
  final String id, title;
  final Uri detail;
  final String? magnet, size, date;
  final List<String> files;
  final int? seeders;
  MovieResource resource(String link) =>
      MovieResource(name: title, magnet: link, size: size, date: date);
}

class ResourceSearchPage {
  const ResourceSearchPage(this.items, {this.next, this.explicitEmpty = false});
  final List<ResourceCandidate> items;
  final Uri? next;
  final bool explicitEmpty;
}

String normalizeResourceText(String text) => String.fromCharCodes(
  text.runes.map((c) => c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c),
).toUpperCase().replaceAll(RegExp('[－–—_]'), '-');

class ResourceQuery {
  ResourceQuery(CatalogItem movie)
    : code = _code(movie.movieCode ?? ''),
      title = movie.title.trim();
  final String? code;
  final String title;
  static String? _code(String value) {
    final text = normalizeResourceText(value).trim();
    final codes = movieCodeRanges(text).toList();
    return codes.length == 1 &&
            codes.single.start == 0 &&
            codes.single.end == text.length
        ? codes.single.query
        : null;
  }

  List<String> get initialQueries {
    if (code == null) return title.length >= 4 ? [title] : [];
    if (code!.startsWith('FC2-PPV-')) {
      final digits = code!.substring(8);
      return [code!, 'FC2 PPV $digits', 'FC2-$digits'];
    }
    return [code!, code!.replaceAll('-', ''), code!.replaceAll('-', ' ')];
  }

  List<String> get expandedQueries {
    final clean = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length < 6 || normalizeResourceText(clean) == code) return [];
    return [clean];
  }

  ResourceMatch? match(ResourceCandidate item) {
    final name = normalizeResourceText(item.title);
    final nameCodes = movieCodeRanges(name).map((c) => c.query).toSet();
    if (code != null) {
      if (nameCodes.contains(code)) {
        return nameCodes.length > 1 ||
                RegExp(
                  '合集|合輯|COMPILATION|PACK',
                  caseSensitive: false,
                ).hasMatch(name)
            ? ResourceMatch.collection
            : ResourceMatch.exact;
      }
      final fileHit = item.files.any(
        (file) =>
            movieCodeRanges(normalizeResourceText(file))
                .any((c) => c.query == code),
      );
      if (fileHit) return ResourceMatch.collection;
      // A different complete identifier is stronger evidence than title overlap.
      if (nameCodes.isNotEmpty) return null;
    }
    String compact(String s) =>
        normalizeResourceText(s)
            .replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');
    var expected = title;
    if (code != null) {
      for (final query in initialQueries) {
        expected = expected.replaceAll(
          RegExp(RegExp.escape(query), caseSensitive: false),
          '',
        );
      }
    }
    final key = compact(expected);
    if (key.length < 6) return null;
    return compact(item.title).contains(key) ||
            item.files.any((f) => compact(f).contains(key))
        ? ResourceMatch.title
        : null;
  }
}
