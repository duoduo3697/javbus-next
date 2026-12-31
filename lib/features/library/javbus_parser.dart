import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../shared/data/catalog.dart';
import '../../shared/data/movie_resources.dart';
import '../../shared/data/magnet_link.dart';
import 'javbus_client.dart';
import 'movie_date.dart';

/// Ephemeral write parameters from a particular authenticated page, never cached.
class JavbusFavoriteControl {
  const JavbusFavoriteControl(this.code, this.token, this.selected, this.page);
  final String code, token;
  final bool selected;
  final Uri page;
}

abstract final class JavbusParser {
  static Map<String, JavbusFavoriteControl> favoriteControls(JavbusPage page) {
    final info = page.document.querySelector('.info');
    final token = page.document
        .querySelector('input#token')
        ?.attributes['value'];
    if (info == null || token == null || token.isEmpty) return {};
    final result = <String, JavbusFavoriteControl>{};
    final actorNodes = <Element>{};
    JavbusFavoriteControl? control(Element node) {
      final code = node.attributes['value'];
      if (code == null || code.isEmpty) return null;
      final title = node.attributes['title'] ?? '';
      final bool selected;
      if (title.contains('取消')) {
        selected = true;
      } else if (title.contains('收藏')) {
        selected = false;
      } else if (node.querySelector('.glyphicon-heart-empty') != null ||
          node.classes.contains('glyphicon-heart-empty')) {
        selected = false;
      } else if (node.querySelector('.glyphicon-heart') != null ||
          node.classes.contains('glyphicon-heart')) {
        selected = true;
      } else {
        return null;
      }
      return JavbusFavoriteControl(code, token, selected, page.uri);
    }

    // Current pages place the native control beside the text link in .info;
    // the separate .star-name portrait list does not contain that control.
    for (final favorite in info.querySelectorAll('.starfav')) {
      final node = favorite.querySelector('.mypointer[value]');
      if (node == null) continue;
      actorNodes.add(node);
      for (
        var row = favorite.parent;
        row != null && row != info;
        row = row.parent
      ) {
        final links = row
            .querySelectorAll('a[href]')
            .where(
              (a) => actressId(page.uri.resolve(a.attributes['href']!)) != null,
            )
            .toList();
        if (links.length != 1) continue;
        final id = actressId(
          page.uri.resolve(links.single.attributes['href']!),
        )!;
        final value = control(node);
        if (value != null) result[id] = value;
        break;
      }
    }
    for (final star in page.document.querySelectorAll('.star-name')) {
      final a = star.localName == 'a' ? star : star.querySelector('a[href]');
      if (a == null || a.attributes['href'] == null) continue;
      final id = actressId(page.uri.resolve(a.attributes['href']!));
      final row = _performerContainer(star);
      final node =
          row.querySelector('.starfav .mypointer[value]') ??
          row.querySelector('.mypointer[value]');
      if (node == null) continue;
      actorNodes.add(node);
      final value = control(node);
      if (id != null && value != null) result[id] = value;
    }
    for (final row in info.querySelectorAll('p')) {
      final links = row
          .querySelectorAll('a[href]')
          .where(
            (a) => {'studio', 'label', 'series'}.contains(
              vendorId(page.uri.resolve(a.attributes['href']!))
                  ?.split(':')
                  .elementAtOrNull(1),
            ),
          )
          .toList();
      final nodes = row.querySelectorAll('.mypointer[value]');
      if (links.length != 1 || nodes.length != 1) continue;
      final value = control(nodes.single);
      if (value != null) {
        result[vendorId(page.uri.resolve(links.single.attributes['href']!))!] =
            value;
      }
    }
    final movieNodes = <Element>[];
    for (final node in info.querySelectorAll('.mypointer[value]')) {
      if (actorNodes.contains(node)) continue;
      var excluded = false;
      for (
        var parent = node.parent;
        parent != null && parent != info;
        parent = parent.parent
      ) {
        if (parent.classes.contains('starfav') ||
            (parent.localName == 'li' &&
                parent.querySelector('.star-name') != null) ||
            (parent.localName == 'p' &&
                parent.querySelector(
                      'a[href*="/studio/"],a[href*="/label/"],a[href*="/series/"],a[href*="/director/"]',
                    ) !=
                    null)) {
          excluded = true;
          break;
        }
      }
      if (!excluded) movieNodes.add(node);
    }
    final id = movieId(page.uri);
    if (id != null && movieNodes.length == 1) {
      final value = control(movieNodes.single);
      if (value != null) result[id] = value;
    }
    return result;
  }

  static List<CatalogItem> favoriteItems(JavbusPage page, ContentKind kind) {
    final nodes = page.document.querySelectorAll(
      kind == ContentKind.movie ? 'a.movie-box' : 'a.avatar-box',
    );
    final result = <String, CatalogItem>{};
    for (final node in nodes) {
      final item = kind == ContentKind.movie
          ? _card(node, page.uri)
          : _actress(node, page.uri);
      if (item == null) throw const CatalogFailure('收藏条目未能完整读取，已有缓存已保留');
      result[item.id] = item;
    }
    return result.values.toList();
  }

  static Uri? _resourcesUri(JavbusPage page) {
    final scripts = page.document
        .querySelectorAll('script')
        .map((e) => e.text)
        .join('\n');
    String? number(String name) =>
        RegExp('\\bvar\\s+$name\\s*=\\s*([0-9]+)\\s*;')
            .firstMatch(scripts)
            ?.group(1);
    String? quoted(String name) =>
        RegExp('''\\bvar\\s+$name\\s*=\\s*(['"])([^'"\\r\\n]+)\\1\\s*;''')
            .firstMatch(scripts)
            ?.group(2);
    final gid = number('gid');
    final uc = number('uc');
    final img = quoted('img');
    final lang = quoted('lang');
    if (gid == null ||
        uc != '0' ||
        img == null ||
        lang == null ||
        !{'zh', 'en', 'ja'}.contains(lang)) {
      return null;
    }
    final image = Uri.tryParse(img);
    if (image == null ||
        image.hasScheme ||
        image.hasAuthority ||
        !image.path.startsWith('/pics/')) {
      return null;
    }
    return Uri.parse('$javbusOrigin/ajax/uncledatoolsbyajax.php').replace(
      queryParameters: {'gid': gid, 'lang': lang, 'img': img, 'uc': uc},
    );
  }

  static List<MovieResource> resources(JavbusPage page) {
    if (page.status != 200 ||
        page.uri.path != '/ajax/uncledatoolsbyajax.php' ||
        !JavbusClient.isSiteUri(page.uri)) {
      throw const CatalogFailure('资源列表暂时不可用，请重试');
    }
    final source = page.source ?? page.document.outerHtml;
    final doc = html.parse('<table>$source</table>');
    final result = <String, MovieResource>{};
    final plain = doc.body?.text ?? '';
    if (RegExp(r'無權|无权|權限不足|权限不足|请先登录|請先登入|請先登錄').hasMatch(plain)) {
      throw const CatalogFailure('当前会话无权读取资源列表');
    }
    if (source.trim().isEmpty) return [];
    var invalid = false;
    for (final row in doc.querySelectorAll('tr')) {
      final cells = row.querySelectorAll('td');
      if (cells.length < 3) continue;
      final link = cells.first.querySelector('a[href^="magnet:"]');
      if (link == null) continue;
      final magnet = link.attributes['href']!;
      if (!isMagnetLink(magnet)) {
        invalid = true;
        continue;
      }
      final name = link.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (name.isEmpty) {
        invalid = true;
        continue;
      }
      final tags = cells.first
          .querySelectorAll('.btn-mini-new, .label, .badge')
          .map((e) => e.text.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
      String? text(Element cell) =>
          cell.text.trim().isEmpty ? null : cell.text.trim();
      result.putIfAbsent(
        magnet,
        () => MovieResource(
          name: name,
          magnet: magnet,
          size: text(cells[1]),
          date: text(cells[2]),
          tags: tags,
        ),
      );
    }
    if (result.isNotEmpty) return uniqueMovieResources(result.values);
    if (!invalid &&
        RegExp(
          r'(?:暫|暂|沒|没|無|无|尚未).{0,12}(?:磁力|种子|種子)|no (?:magnet|torrent)',
          caseSensitive: false,
        ).hasMatch(plain)) {
      return [];
    }
    throw const CatalogFailure('未能识别资源列表，网站结构可能已变化');
  }

  static Element _performerContainer(Element node) {
    Element? singleRow;
    for (var parent = node.parent; parent != null; parent = parent.parent) {
      if (parent.localName == 'li') return parent;
      if (parent.localName == 'p' &&
          parent.querySelectorAll('.star-name').length == 1) {
        singleRow = parent;
      }
    }
    return singleRow ?? node;
  }

  static String? _taxonomyId(Uri uri, String path, String kind) {
    if (!JavbusClient.isSiteUri(uri) ||
        uri.pathSegments.length != 2 ||
        uri.pathSegments.first != path ||
        !(kind == 'genre'
                ? RegExp(r'^[A-Za-z0-9_]{1,64}(?:-[A-Za-z0-9_]{1,64}){0,199}$')
                : RegExp(r'^[A-Za-z0-9_-]{1,64}$'))
            .hasMatch(uri.pathSegments[1])) {
      return null;
    }
    return 'javbus:$kind:${uri.pathSegments[1]}';
  }

  static String? genreId(Uri uri) => _taxonomyId(uri, 'genre', 'genre');
  static String? actressId(Uri uri) => _taxonomyId(uri, 'star', 'actress');
  static String? vendorId(Uri uri) =>
      _taxonomyId(uri, 'studio', 'studio') ??
      _taxonomyId(uri, 'label', 'label') ??
      _taxonomyId(uri, 'series', 'series');

  static Uri? taxonomyUri(String id) {
    final path = id.startsWith('javbus:genre:')
        ? 'genre'
        : id.startsWith('javbus:actress:')
        ? 'star'
        : id.startsWith('javbus:studio:')
        ? 'studio'
        : id.startsWith('javbus:label:')
        ? 'label'
        : id.startsWith('javbus:series:')
        ? 'series'
        : null;
    if (path == null) return null;
    final uri = Uri.tryParse('$javbusOrigin/$path/${id.split(':').last}');
    if (uri == null ||
        (path == 'genre'
                ? genreId(uri)
                : path == 'star'
                ? actressId(uri)
                : vendorId(uri)) !=
            id) {
      return null;
    }
    return uri;
  }

  static bool matchesMoviePath(
    Uri uri, {
    required bool search,
    String? filter,
  }) {
    if (!JavbusClient.isSiteUri(uri)) return false;
    if (filter != null) {
      final base = taxonomyUri(filter);
      return base != null &&
          RegExp('^${RegExp.escape(base.path)}(?:/[0-9]+)?/?\$')
              .hasMatch(uri.path);
    }
    return search
        ? uri.path.startsWith('/search/')
        : RegExp(r'^/(page/\d+/?)?$').hasMatch(uri.path);
  }

  static bool _emptyResult(JavbusPage page) =>
      RegExp(
        r'沒有(?:您要的)?結果|没有(?:您要的)?结果|查無搜尋結果|查无搜索结果|no (?:search )?results',
        caseSensitive: false,
      ).hasMatch(
        '${page.document.querySelector('title')?.text ?? ''} ${page.document.querySelectorAll('h1,h2,h3,h4').map((e) => e.text).join(' ')}',
      );

  static CatalogGenre? _genre(Element node, Uri page, {String? group}) {
    final href = node.attributes['href'];
    if (href == null) return null;
    final id = genreId(page.resolve(href));
    final name = node.text.trim();
    return id == null || name.isEmpty
        ? null
        : CatalogGenre(id: id, name: name, group: group);
  }

  static List<CatalogGenre> genres(JavbusPage page) {
    if (page.status != 200 || page.uri.path != '/genre') {
      throw const CatalogFailure('类型目录暂时不可用，请重试');
    }
    final result = <String, CatalogGenre>{};
    for (final group in page.document.querySelectorAll('.genre-box')) {
      final heading = group.previousElementSibling;
      for (final node in group.querySelectorAll('a[href]')) {
        final item = _genre(
          node,
          page.uri,
          group: heading?.localName == 'h4' ? heading?.text.trim() : null,
        );
        if (item != null) result.putIfAbsent(item.id, () => item);
      }
    }
    if (result.isEmpty) throw const CatalogFailure('未能识别类型目录，网站结构可能已变化');
    return result.values.toList();
  }

  static CatalogItem? _actress(
    Element node,
    Uri page, {
    String? href,
    String? name,
    String? favoritePageUrl,
  }) {
    href ??= node.attributes['href'];
    if (href == null) return null;
    final uri = page.resolve(href);
    final id = actressId(uri);
    final image = node.querySelector('img');
    name ??=
        node.querySelector('.photo-info span')?.text.trim() ??
        image?.attributes['title']?.trim();
    if (id == null || name == null || name.isEmpty) return null;
    return CatalogItem(
      id: id,
      kind: ContentKind.actress,
      title: name,
      subtitle: '',
      body: '',

      pageUrl: taxonomyUri(id).toString(),
      favoritePageUrl: favoritePageUrl,
      coverUrl: imageUri(
        page,
        image?.attributes['data-src'] ?? image?.attributes['src'],
      )?.toString(),
    );
  }

  static bool matchesActressList(Uri uri, {String keyword = ''}) {
    if (!JavbusClient.isSiteUri(uri)) return false;
    if (keyword.isEmpty) {
      return RegExp(r'^/actresses(?:/\d+)?/?$').hasMatch(uri.path);
    }
    final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
    return (parts.length == 2 ||
            (parts.length == 3 && RegExp(r'^\d+$').hasMatch(parts.last))) &&
        parts.first == 'searchstar' &&
        parts[1] == keyword;
  }

  static ContentPage actresses(
    JavbusPage page,
    int index, {
    String keyword = '',
  }) {
    if (page.status != 200 || !matchesActressList(page.uri, keyword: keyword)) {
      if (matchesActressList(page.uri, keyword: keyword) &&
          keyword.isNotEmpty &&
          page.status == 404 &&
          _emptyResult(page)) {
        return const ContentPage([], null);
      }
      throw const CatalogFailure('演员目录暂时不可用，请重试');
    }
    final result = <String, CatalogItem>{};
    final nodes = page.document.querySelectorAll('a.avatar-box');
    for (final node in nodes) {
      final item = _actress(node, page.uri);
      if (item != null) result.putIfAbsent(item.id, () => item);
    }
    final outsideScope =
        keyword.isNotEmpty &&
        nodes.isNotEmpty &&
        nodes.every((node) {
          final uri = page.uri.resolve(node.attributes['href'] ?? '');
          return JavbusClient.isSiteUri(uri) &&
              RegExp(r'^/uncensored/star/[A-Za-z0-9_-]+$').hasMatch(uri.path);
        });
    if (result.isEmpty && !_emptyResult(page) && !outsideScope) {
      throw const CatalogFailure('未能识别演员目录，网站结构可能已变化');
    }
    final next = _next(
      page,
      (uri) => matchesActressList(uri, keyword: keyword),
    );
    return ContentPage(
      result.values.toList(),
      next == null ? null : index + 1,
      nextUrl: next,
    );
  }

  static Uri? _next(JavbusPage page, bool Function(Uri) matches) {
    final node = page.document.querySelector('#next');
    final href = node?.attributes['href'];
    if (href == null ||
        href.isEmpty ||
        href == '#' ||
        node!.classes.contains('disabled') ||
        (node.parent?.classes.contains('disabled') ?? false)) {
      return null;
    }
    final next = page.uri.resolve(href);
    if (!JavbusClient.isSiteUri(next) || next == page.uri || !matches(next)) {
      throw const CatalogFailure('网站分页信息异常，请刷新后重试');
    }
    return next;
  }

  static CatalogItem actressDetail(
    JavbusPage page,
    String id, {
    MovieRange worksRange = MovieRange.all,
  }) {
    final box = page.document.querySelector('div.avatar-box');
    final item = box == null
        ? null
        : _actress(box, page.uri, href: page.uri.toString());
    if (page.status != 200 || item == null || item.id != id) {
      throw const CatalogFailure('演员资料已不可用或网站结构发生变化');
    }
    const labels = {
      '生日': '生日',
      '年齡': '年龄',
      '年龄': '年龄',
      '身高': '身高',
      '罩杯': '罩杯',
      '胸圍': '胸围',
      '胸围': '胸围',
      '腰圍': '腰围',
      '腰围': '腰围',
      '臀圍': '臀围',
      '臀围': '臀围',
      '愛好': '爱好',
      '爱好': '爱好',
      '出生地': '出生地',
    };
    final fields = <String, String>{};
    for (final p in box!.querySelectorAll('.photo-info p')) {
      final text = p.text.trim();
      final delimiter = text.indexOf(RegExp('[:：]'));
      if (delimiter < 0) continue;
      final label = labels[text.substring(0, delimiter).trim()];
      final value = text.substring(delimiter + 1).trim();
      if (label != null &&
          value.isNotEmpty &&
          !['N/A', '--', '0000-00-00'].contains(value)) {
        fields[label] = value;
      }
    }
    ContentPage? works;
    CatalogFailure? error;
    try {
      works = listing(page, 0, search: false, filter: id, allowEmpty: true);
    } on CatalogFailure catch (failure) {
      error = failure;
    }
    return CatalogItem(
      id: id,
      kind: ContentKind.actress,
      title: item.title,
      subtitle: item.subtitle,
      body: '',

      pageUrl: item.pageUrl,
      coverUrl: item.coverUrl,
      actressInfo: ActressInfo(
        fields: fields,
        firstWorks: works,
        worksError: error,
        worksRange: worksRange,
      ),
    );
  }

  static String? movieId(Uri uri) {
    if (!JavbusClient.isSiteUri(uri) || uri.pathSegments.length != 1) {
      return null;
    }
    final code = uri.pathSegments.single.toUpperCase();
    // Older actor summaries could carry the directory as a movie source.
    if (code == 'ACTRESSES' || code == 'GENRE') return null;
    return RegExp(r'^[A-Z0-9][A-Z0-9_-]{1,99}$').hasMatch(code)
        ? 'javbus:movie:$code'
        : null;
  }

  static Uri? imageUri(Uri page, String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final uri = page.resolve(value.trim());
    return uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty
        ? uri
        : null;
  }

  static CatalogItem? _card(Element card, Uri page) {
    final href = card.attributes['href'];
    if (href == null) return null;
    final uri = page.resolve(href);
    final id = movieId(uri);
    if (id == null) return null;
    final image = card.querySelector('img');
    final title =
        (image?.attributes['title'] ??
                image?.attributes['alt'] ??
                card
                    .querySelector('.photo-info span')
                    ?.nodes
                    .firstOrNull
                    ?.text ??
                card.attributes['title'] ??
                '')
            .trim();
    if (title.isEmpty) return null;
    final dates = card
        .querySelectorAll('date')
        .map((e) => e.text.trim())
        .toList();
    final releaseDate = dates
        .where((date) => MovieDate.parse(date) != null)
        .firstOrNull;
    final movieCode = dates
        .where((date) => date.isNotEmpty && MovieDate.parse(date) == null)
        .firstOrNull;
    return CatalogItem(
      id: id,
      kind: ContentKind.movie,
      title: title,
      releaseDate: releaseDate,
      movieCode: movieCode ?? id.substring('javbus:movie:'.length),
      resourceTags: card
          .querySelectorAll('.item-tag button')
          .map((e) => e.text.trim())
          .where((tag) => tag == '高清' || tag == '字幕')
          .toSet()
          .toList(),
      subtitle: dates.isEmpty
          ? id.substring('javbus:movie:'.length)
          : dates.join('  ·  '),
      body: '',

      pageUrl: uri.replace(query: null, fragment: null).toString(),
      coverUrl: imageUri(
        page,
        image?.attributes['data-src'] ?? image?.attributes['src'],
      )?.toString(),
    );
  }

  static ContentPage listing(
    JavbusPage page,
    int index, {
    required bool search,
    String? filter,
    bool allowEmpty = false,
  }) {
    final document = page.document;
    if (!matchesMoviePath(page.uri, search: search, filter: filter)) {
      throw const CatalogFailure('网站返回的列表与当前筛选不匹配');
    }
    final explicitlyEmpty = _emptyResult(page);
    final nodes = document.querySelectorAll('a.movie-box');
    if ((search || (allowEmpty && filter != null)) &&
        nodes.isEmpty &&
        explicitlyEmpty) {
      return const ContentPage([], null);
    }
    if (page.status == 404) throw const CatalogFailure('页面已不存在或暂时不可用');
    if (nodes.isEmpty &&
        filter != null &&
        RegExp(r'無權|无权|權限不足|权限不足|请先登录|請先登入|請先登錄')
            .hasMatch(document.body?.text ?? '')) {
      throw const CatalogFailure('当前会话无权读取此影片列表');
    }
    if (nodes.isEmpty &&
        filter != null &&
        (explicitlyEmpty ||
            (allowEmpty && document.querySelector('#waterfall') != null))) {
      return const ContentPage([], null);
    }
    final items = <String, CatalogItem>{};
    for (final node in nodes) {
      final item = _card(node, page.uri);
      if (item != null) items.putIfAbsent(item.id, () => item);
    }
    if (items.isEmpty) throw const CatalogFailure('未能识别影片列表，网站结构可能已变化');
    final next = _next(
      page,
      (uri) => matchesMoviePath(uri, search: search, filter: filter),
    );
    return ContentPage(
      items.values.toList(),
      next == null ? null : index + 1,
      nextUrl: next,
    );
  }

  static CatalogItem detail(
    JavbusPage page,
    String expectedId, {
    String? posterUrl,
    List<String> resourceTags = const [],
  }) {
    if (page.status == 404) throw const CatalogFailure('影片已不存在或暂时不可用');
    final document = page.document;
    final cover = document.querySelector('.bigImage');
    final title = document.querySelector('.container h3')?.text.trim() ?? '';
    if (movieId(page.uri) != expectedId ||
        cover == null ||
        title.isEmpty ||
        document.querySelector('.info') == null) {
      throw const CatalogFailure('未能识别影片详情，网站结构可能已变化');
    }
    const labels = {
      '識別碼': '识别码',
      '识别码': '识别码',
      '發行日期': '发行日期',
      '发行日期': '发行日期',
      '長度': '时长',
      '长度': '时长',
      '時長': '时长',
      '时长': '时长',
      '導演': '导演',
      '导演': '导演',
      '製作商': '制作商',
      '制作商': '制作商',
      '發行商': '发行商',
      '发行商': '发行商',
      '系列': '系列',
    };
    final fields = <String, String>{};
    final vendors = <String, CatalogVendor>{};
    for (final p in document.querySelectorAll('.info p')) {
      final header = p.querySelector('.header');
      if (header == null) continue;
      final label = labels[header.text.replaceAll(RegExp(r'[:：\s]'), '')];
      if (label == null) continue;
      if (label == '制作商' || label == '发行商' || label == '系列') {
        for (final anchor in p.querySelectorAll('a[href]')) {
          final uri = page.uri.resolve(anchor.attributes['href']!);
          final id = vendorId(uri);
          final name = anchor.text.trim();
          if (id != null &&
              name.isNotEmpty &&
              uri.pathSegments.first ==
                  switch (label) {
                    '制作商' => 'studio',
                    '发行商' => 'label',
                    _ => 'series',
                  }) {
            vendors[label] = CatalogVendor(id: id, name: name);
            break;
          }
        }
      }
      final copy = p.clone(true);
      for (final control in copy.querySelectorAll(
        '.header, .mypointer, script, input, button',
      )) {
        control.remove();
      }
      final value = copy.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value.isNotEmpty) fields[label] = value;
    }
    final tags = document
        .querySelectorAll('.info a[href*="/genre/"]')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final performers = document
        .querySelectorAll('.star-name')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final actresses = <String, CatalogItem>{};
    final favoritePageUrl = page.uri.resolve(page.uri.path).toString();
    for (final node in document.querySelectorAll('.star-name')) {
      final link = node.localName == 'a' ? node : node.querySelector('a[href]');
      if (link == null) continue;
      final item = _actress(
        _performerContainer(node),
        page.uri,
        href: link.attributes['href'],
        name: link.text.trim(),
        favoritePageUrl: favoritePageUrl,
      );
      if (item != null &&
          (actresses[item.id]?.coverUrl == null || item.coverUrl != null)) {
        actresses[item.id] = item;
      }
    }
    final genres = <String, CatalogGenre>{};
    for (final node in document.querySelectorAll('.info a[href]')) {
      final genre = _genre(node, page.uri);
      if (genre != null) genres[genre.id] = genre;
    }
    final samples = <MovieImage>[];
    final seen = <String>{};
    for (final sample in document.querySelectorAll(
      '#sample-waterfall .sample-box',
    )) {
      final full = imageUri(page.uri, sample.attributes['href']);
      final image = sample.querySelector('img');
      final thumb = imageUri(
        page.uri,
        image?.attributes['data-src'] ?? image?.attributes['src'],
      );
      if (full != null && seen.add(full.toString())) {
        samples.add(MovieImage((thumb ?? full).toString(), full.toString()));
      }
    }
    return CatalogItem(
      id: expectedId,
      kind: ContentKind.movie,
      movieCode: fields['识别码'],
      resourceTags: resourceTags,
      releaseDate: MovieDate.parse(fields['发行日期']) == null
          ? null
          : fields['发行日期'],
      title: title,
      subtitle: [
        fields['识别码'] ?? expectedId.substring('javbus:movie:'.length),
        ?fields['发行日期'],
      ].join('  ·  '),
      body: '',

      pageUrl: page.uri.replace(query: null, fragment: null).toString(),
      coverUrl:
          posterUrl ?? imageUri(page.uri, cover.attributes['href'])?.toString(),
      tags: tags,
      movieInfo: MovieInfo(
        fullCoverUrl: imageUri(page.uri, cover.attributes['href'])?.toString(),
        favoriteOwner: page.owner,
        favoriteRevision: page.favoriteRevision,
        siteFavorites: favoriteControls(page)
            .map((id, value) => MapEntry(id, value.selected)),
        resourcesUri: _resourcesUri(page),
        fields: fields,
        performers: performers,
        images: samples,
        actresses: actresses.values.toList(),
        genres: genres.values.toList(),
        vendors: vendors,
        relatedMovies: _relatedMovies(page, expectedId),
      ),
    );
  }

  static List<CatalogItem> _relatedMovies(JavbusPage page, String currentId) {
    final result = <String, CatalogItem>{};
    // The forum-hot-post block reuses this ID; only the movie section is relevant.
    for (final block in page.document.querySelectorAll(
      '[id="related-waterfall"]',
    )) {
      final heading = block.previousElementSibling;
      if (heading == null ||
          !{'h3', 'h4'}.contains(heading.localName) ||
          !{'同類影片', '同类影片'}.contains(heading.text.trim())) {
        continue;
      }
      for (final node in block.querySelectorAll('a.movie-box[href]')) {
        try {
          final uri = page.uri.resolve(node.attributes['href']!);
          if (uri.hasQuery ||
              uri.hasFragment ||
              !RegExp(r'\d').hasMatch(uri.path)) {
            continue;
          }
          final item = _card(node, page.uri);
          if (item != null && item.id != currentId) {
            result.putIfAbsent(item.id, () => item);
          }
        } on FormatException {
          // An invalid optional recommendation cannot discard the main detail.
        }
      }
    }
    return result.values.toList();
  }
}
