import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../shared/data/catalog.dart';
import '../../shared/data/magnet_link.dart';
import 'resource_search_models.dart';

class ResourceSearchParser {
  static ResourceSearchPage parse(ResourceSite site, Uri uri, String body) {
    final doc = html.parse(body);
    final text = doc.body?.text ?? '';
    if (doc.querySelector('#challenge-form, .cf-turnstile') != null ||
        RegExp(
          'Just a moment|Checking your browser|Attention Required',
          caseSensitive: false,
        ).hasMatch(doc.querySelector('title')?.text ?? '')) {
      throw const CatalogFailure(
        '来源需要浏览器验证',
        kind: CatalogFailureKind.verification,
      );
    }
    final items = <ResourceCandidate>[];
    Uri? next;
    bool empty = false;
    var excludedCategories = 0;
    String? value(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
    switch (site) {
      case ResourceSite.magnet:
        if (doc.querySelector('form[action="/search"] input[name="q"]') ==
            null) {
          throw const CatalogFailure(
            '搜索页面结构已变化',
            kind: CatalogFailureKind.malformed,
          );
        }
        for (final row in doc.querySelectorAll('table.file-list tr')) {
          final a = row.querySelector('td.result-title a');
          if (a == null) continue;
          final detail = uri.resolve(a.attributes['href'] ?? '');
          if (!site.accepts(detail) ||
              !RegExp(r'^/![A-Za-z0-9]+$').hasMatch(detail.path)) {
            continue;
          }
          items.add(
            ResourceCandidate(
              site: site,
              id: detail.path,
              title: a.text.trim(),
              detail: detail,
              size: value(row.querySelector('.result-meta > div')?.text),
              date: value(row.querySelector('.result-date')?.text),
            ),
          );
        }
        empty = text.contains("We couldn't find anything");
        next = _next(site, uri, doc);
      case ResourceSite.kitty:
        if (doc.querySelector('input[name="key"]') == null) {
          throw const CatalogFailure(
            '搜索页面结构已变化',
            kind: CatalogFailureKind.malformed,
          );
        }
        for (final panel in doc.querySelectorAll('.search-panel')) {
          final a = panel.querySelector('a.list-title[href^="/bt/"]');
          if (a == null) continue;
          final detail = uri.resolve(a.attributes['href']!);
          if (!site.accepts(detail) ||
              !RegExp(r'^/bt/[a-fA-F0-9]{40}$').hasMatch(detail.path)) {
            continue;
          }
          final info = panel.querySelectorAll('.panel-footer .info-item');
          items.add(
            ResourceCandidate(
              site: site,
              id: detail.path,
              title: a.text.trim(),
              detail: detail,
              size: info.isNotEmpty ? value(info[0].text) : null,
              date: info.length > 2 ? value(info[2].text) : null,
              files: panel
                  .querySelectorAll('li.list-file > span:first-child')
                  .map((e) => e.text.trim())
                  .toList(),
            ),
          );
        }
        next = _next(site, uri, doc);
      // A recognized form with no cards is an observed, but unconfirmed empty response.
      case ResourceSite.sukebei:
      case ResourceSite.u9:
      case ResourceSite.u3:
        final table = doc.querySelector(
          site == ResourceSite.sukebei ? 'table.torrent-list' : 'table',
        );
        empty = text.contains('No results found');
        if (table == null && !empty) {
          throw const CatalogFailure(
            '搜索页面结构已变化',
            kind: CatalogFailureKind.malformed,
          );
        }
        for (final row in table?.querySelectorAll('tbody tr') ?? <Element>[]) {
          final category = row.querySelector('td a')?.attributes['href'];
          if (category != null) {
            final params = uri.resolve(category).queryParameters;
            if ((site == ResourceSite.sukebei &&
                    params['c'] != null &&
                    params['c'] != '2_2') ||
                (site != ResourceSite.sukebei &&
                    params['type'] != null &&
                    !['Video', 'U3C3', '2'].contains(params['type']))) {
              excludedCategories++;
              continue;
            }
          }
          final a = row.querySelector(
            site == ResourceSite.sukebei
                ? 'a[href^="/view/"]:not([href*="#"])'
                : site == ResourceSite.u9
                ? 'a[href^="/view/"]:not([href*="#"])'
                : 'a[href^="/view?id="]:not([href*="#"])',
          );
          final link = row
              .querySelector('a[href^="magnet:?"]')
              ?.attributes['href'];
          if (a == null || link == null || !isMagnetLink(link)) continue;
          final detail = uri.resolve(a.attributes['href']!);
          if (!site.accepts(detail)) continue;
          final cells = row.querySelectorAll('td');
          final nyaa = site == ResourceSite.sukebei;
          items.add(
            ResourceCandidate(
              site: site,
              id: magnetIdentity(link) ?? detail.toString(),
              title: a.text.trim(),
              detail: detail,
              magnet: link,
              size: cells.length > 3 ? value(cells[3].text) : null,
              date: cells.length > 4 ? value(cells[4].text) : null,
              seeders: nyaa && cells.length > 5
                  ? int.tryParse(cells[5].text.trim())
                  : null,
            ),
          );
        }
        next = _next(site, uri, doc);
        if (site == ResourceSite.u3) {
          final scripts = doc
              .querySelectorAll('script')
              .map((e) => e.text)
              .join('\n');
          final current = int.tryParse(
            RegExp(r'currentPage:\s*(\d+)').firstMatch(scripts)?[1] ?? '',
          );
          final total = int.tryParse(
            RegExp(r'totalPages:\s*(\d+)').firstMatch(scripts)?[1] ?? '',
          );
          final page = int.tryParse(uri.queryParameters['p'] ?? '1');
          if (current != null && page != current) {
            throw const CatalogFailure(
              '来源返回了其他页',
              kind: CatalogFailureKind.malformed,
            );
          }
          if (current != null && total != null && current < total) {
            next = uri.replace(
              queryParameters: {...uri.queryParameters, 'p': '${current + 1}'},
            );
          }
        }
    }
    // Never mistake malformed nonempty results for a successful empty search.
    if (items.isEmpty &&
        !empty &&
        excludedCategories == 0 &&
        doc.querySelector('a[href^="magnet:?"]') != null) {
      throw const CatalogFailure(
        '未能识别搜索结果',
        kind: CatalogFailureKind.malformed,
      );
    }
    return ResourceSearchPage(items, next: next, explicitEmpty: empty);
  }

  static Uri? _next(ResourceSite site, Uri current, Document doc) {
    final key = switch (site) {
      ResourceSite.magnet || ResourceSite.kitty => 'page',
      _ => 'p',
    };
    final page = int.tryParse(current.queryParameters[key] ?? '1') ?? 1;
    for (final a in doc.querySelectorAll('a[href]')) {
      final link = current.resolve(a.attributes['href']!);
      if (!site.accepts(link) ||
          link.path != current.path ||
          link.queryParametersAll.values.any((values) => values.length != 1)) {
        continue;
      }
      if (int.tryParse(link.queryParameters[key] ?? '') != page + 1) continue;
      final expected = current.queryParameters;
      if (expected.entries.any(
        (e) => e.key != key && link.queryParameters[e.key] != e.value,
      )) {
        continue;
      }
      if (link.queryParameters.keys.any(
        (k) => k != key && !expected.containsKey(k),
      )) {
        continue;
      }
      return link;
    }
    if (site == ResourceSite.kitty &&
        doc.querySelector('a[onclick*="searchPage(${page + 1})"]') != null) {
      return current.replace(
        queryParameters: {...current.queryParameters, key: '${page + 1}'},
      );
    }
    return null;
  }

  static String u3Token(String body) {
    final match = RegExp(r'''var\s+nmefafej\s*=\s*["']([A-Za-z0-9]+)["']''')
        .allMatches(body.replaceAll(RegExp(r'//[^\n]*'), ''))
        .firstOrNull;
    if (match == null) {
      throw const CatalogFailure(
        '未能读取搜索参数',
        kind: CatalogFailureKind.malformed,
      );
    }
    return match[1]!;
  }

  static String detailMagnet(ResourceCandidate item, String body) {
    final doc = html.parse(body);
    final links = item.site == ResourceSite.kitty
        ? [doc.querySelector('#detail-magnet-panel #magnet')?.text.trim()]
        : doc
              .querySelectorAll('a[href^="magnet:?"]')
              .map((e) => e.attributes['href'])
              .toList();
    final valid = links.whereType<String>().where(isMagnetLink).toList();
    if (valid.isEmpty) {
      throw const CatalogFailure(
        '未能读取磁力链接',
        kind: CatalogFailureKind.malformed,
      );
    }
    if (item.site == ResourceSite.kitty &&
        magnetIdentity(valid.first) !=
            'btih:${item.detail.pathSegments.last.toLowerCase()}') {
      throw const CatalogFailure('资源标识不一致', kind: CatalogFailureKind.malformed);
    }
    return valid.first;
  }
}
