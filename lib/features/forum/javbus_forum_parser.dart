import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/download_link.dart';
import '../library/javbus_client.dart';
import 'forum_read_repository.dart';
import 'forum_time.dart';

abstract final class JavbusForumParser {
  static ForumBoard? board(String? value) =>
      ForumBoard.values.where((b) => b.id.toString() == value).firstOrNull;
  static Uri? webUri(Uri base, String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final Uri uri;
    try {
      uri = base.resolve(raw.trim().replaceAll('&amp;', '&'));
    } on FormatException {
      return null;
    }
    return {'https', 'http'}.contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  static Uri? mediaUri(Uri base, String? raw) {
    var uri = webUri(base, raw);
    if (uri == null) return null;
    if (uri.scheme == 'http') {
      uri = uri.replace(scheme: 'https', port: uri.port == 80 ? 443 : uri.port);
    }
    return uri.scheme == 'https' && uri.port == 443 ? uri : null;
  }

  static String? tid(Uri uri) {
    if (!JavbusClient.isSiteUri(uri)) return null;
    final value =
        uri.path == '/forum/forum.php' &&
            uri.queryParameters['mod'] == 'viewthread'
        ? uri.queryParameters['tid']
        : RegExp(r'^/forum/thread-(\d+)-\d+-\d+\.html$')
              .firstMatch(uri.path)
              ?.group(1);
    return value != null && RegExp(r'^[1-9]\d*$').hasMatch(value)
        ? value
        : null;
  }

  static String? postId(Uri uri) {
    final n = tid(uri);
    return n == null ? null : 'javbus:post:$n';
  }

  static Uri threadUri(String id, {int page = 1}) {
    final value = RegExp(r'^javbus:post:([1-9]\d*)$').firstMatch(id)?.group(1);
    if (value == null) throw const CatalogFailure('帖子标识无效');
    return Uri.parse('$javbusOrigin/forum/forum.php').replace(
      queryParameters: {'mod': 'viewthread', 'tid': value, 'page': '$page'},
    );
  }

  static Uri canonicalThreadUri(Uri uri) {
    final id = postId(uri);
    if (id == null) throw const CatalogFailure('帖子地址无效');
    final page =
        int.tryParse(uri.queryParameters['page'] ?? '') ??
        int.tryParse(
          RegExp(r'^/forum/thread-\d+-(\d+)-').firstMatch(uri.path)?[1] ?? '',
        ) ??
        1;
    if (page < 1) throw const CatalogFailure('帖子页码无效');
    return threadUri(id, page: page);
  }

  static void check(JavbusPage page) {
    if (page.status == 404) throw const CatalogAccessFailure('帖子已删除或无法访问');
    final alert =
        page.document.querySelector('#messagetext') ??
        (page.document.querySelector('#threadlist,.t_f') == null
            ? page.document.querySelector('.alert_error,.alert_info')
            : null);
    if (alert != null) {
      final s = alert.text;
      if (RegExp(r'秒.{0,16}(?:搜索|搜尋)|搜索.{0,16}频繁|搜尋.{0,16}頻繁').hasMatch(s)) {
        throw const CatalogFailure('网站限制搜索频率，请稍后再试');
      }
      if (RegExp(r'登录|登錄|登錄後|登陸').hasMatch(s)) {
        throw const CatalogAccessFailure('网站要求登录后浏览论坛');
      }
      if (RegExp(r'权限|權限|阅读|閱讀|无权|無權|密碼|密码').hasMatch(s)) {
        throw const CatalogAccessFailure('当前会话无权查看此内容');
      }
      if (RegExp(r'不存在|刪除|删除|指定的主題|指定的主题').hasMatch(s)) {
        throw const CatalogAccessFailure('帖子已删除或无法访问');
      }
      if (!RegExp(r'沒有|没有|未找到|沒有找到|找不到').hasMatch(s)) {
        throw const CatalogFailure('网站暂未返回可读取的内容，请稍后重试');
      }
    }
  }

  static String text(Element? e) =>
      e?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  static String? userId(Element? root, Uri base) {
    if (root == null) return null;
    for (final link in [
      if (root.localName == 'a') root,
      ...root.querySelectorAll('a[href]'),
    ]) {
      final u = webUri(base, link.attributes['href']);
      final uid = u?.queryParameters['uid'];
      if (u != null &&
          JavbusClient.isSiteUri(u) &&
          u.path == '/forum/home.php' &&
          u.queryParameters['mod'] == 'space' &&
          uid != null &&
          RegExp(r'^[1-9]\d*$').hasMatch(uid)) {
        return uid;
      }
    }
    return null;
  }

  static String? avatar(Element? root, Uri base) {
    final img = root?.querySelector(
      root.classes.contains('psta')
          ? 'img'
          : '.avatar img,.avt img,.post_avatar img,.nthread_avatar img',
    );
    return mediaUri(base, img?.attributes['src'])?.toString();
  }

  static String? userAvatar(String? uid, Document document, Uri base) {
    if (uid == null || uid.length > 9) return null;
    final digits = uid.padLeft(9, '0');
    for (final image in document.querySelectorAll(
      '.avatar img,.post_avatar img',
    )) {
      final seed = mediaUri(base, image.attributes['src']);
      if (seed == null || seed.hasQuery) continue;
      final match = RegExp(
        r'^(.*?/data/avatar/)(\d{3})/(\d{2})/(\d{2})/(\d{2})_avatar_(small|middle|big)\.jpg$',
      ).firstMatch(seed.path);
      if (match == null) continue;
      Element? post = image.parent;
      while (post != null && !RegExp(r'^post_\d+$').hasMatch(post.id)) {
        post = post.parent;
      }
      final known = userId(
        post?.querySelector('.authi a[href*="space"]'),
        base,
      );
      if (known == null ||
          '${match[2]}${match[3]}${match[4]}${match[5]}' !=
              known.padLeft(9, '0')) {
        continue;
      }
      return seed
          .replace(
            path:
                '${match[1]}${digits.substring(0, 3)}/${digits.substring(3, 5)}/${digits.substring(5, 7)}/${digits.substring(7)}_avatar_middle.jpg',
          )
          .toString();
    }
    return null;
  }

  static String category(String value) =>
      const {
        '韓國': '韩国',
        '歐美': '欧美',
        '國產': '国产',
        '動漫遊戲': '动漫游戏',
        '帶帶我': '带带我',
        '上車中': '上车中',
        '已上車': '已上车',
      }[value] ??
      value;
  static Uri? next(JavbusPage page, bool Function(Uri) matches) {
    final link = page.document.querySelector(
      '.pg a.nxt,.pg a[rel="next"],a#next',
    );
    final raw = link?.attributes['href'];
    if (raw == null || raw == '#' || raw.isEmpty) return null;
    if (raw.trim().toLowerCase().startsWith('javascript:')) {
      // Some site templates render a disabled next control as javascript:;.
      // Use a verified adjacent numeric link when present; never run its script.
      int number(Uri u) =>
          int.tryParse(u.queryParameters['page'] ?? '') ??
          int.tryParse(
            RegExp(r'^/forum/thread-\d+-(\d+)-').firstMatch(u.path)?[1] ?? '',
          ) ??
          1;
      final current = number(page.uri);
      final later = page.document
          .querySelectorAll('.pg a[href]')
          .map((a) => page.uri.resolve(a.attributes['href']!))
          .where((u) => matches(u) && number(u) > current)
          .toList();
      final adjacent = later.where((u) => number(u) == current + 1).firstOrNull;
      if (adjacent == null && later.isNotEmpty) {
        throw const CatalogFailure('论坛分页缺少相邻页，已有内容已保留');
      }
      return adjacent;
    }
    final uri = page.uri.resolve(raw);
    if (!matches(uri) || uri == page.uri) {
      throw const CatalogFailure('论坛分页信息异常，已有内容已保留');
    }
    return uri;
  }

  static bool matchesBoard(Uri uri, FeedQuery query) {
    final p = uri.queryParameters;
    return JavbusClient.isSiteUri(uri) &&
        uri.queryParametersAll.values.every(
          (values) => values.toSet().length <= 1,
        ) &&
        uri.path == '/forum/forum.php' &&
        p['mod'] == 'forumdisplay' &&
        p['fid'] == '${query.board?.id}' &&
        p['typeid'] == typeId(query.board!, query.filter) &&
        (p['orderby'] ?? 'lastpost') == query.order.siteValue &&
        (p['dateline'] == null || p['dateline'] == '0'
                ? null
                : p['dateline']) ==
            query.activity.seconds?.toString() &&
        (p['digest'] == null || p['digest'] == '0' ? null : p['digest']) ==
            (query.digestOnly ? '1' : null) &&
        (p['specialtype'] == null || p['specialtype'] == ''
                ? null
                : p['specialtype']) ==
            (query.pollsOnly ? 'poll' : null) &&
        const [
          null,
          '',
          'typeid',
          'author',
          'lastpost',
          'reply',
          'dateline',
          'digest',
          'specialtype',
        ].contains(p['filter']);
  }

  static String? typeId(ForumBoard board, String? filter) {
    if (filter == null) return null;
    final values = board == ForumBoard.discussion
        ? {
            '交流': '7',
            '日本': '8',
            '韩国': '9',
            '欧美': '10',
            '国产': '11',
            '动漫游戏': '12',
            '性息': '13',
            '字幕': '14',
          }
        : board == ForumBoard.help
        ? {'带带我': '4', '上车中': '6', '已上车': '5'}
        : <String, String>{};
    final value = values[filter];
    if (value == null) throw const CatalogFailure('当前论坛分类不可用');
    return value;
  }

  static CatalogItem? listingItem(
    Element row,
    Uri base,
    ForumBoard? board, {
    bool search = false,
  }) {
    final anchor = row.querySelector(
      search
          ? 'h3 a[href],.xs3 a[href]'
          : '.post_infolist_tit a.s,a.s.xst,a.xst',
    );
    final href = anchor?.attributes['href'];
    final uri = href == null ? null : webUri(base, href);
    if (uri == null || postId(uri) == null) return null;
    final title = text(anchor);
    if (title.isEmpty) return null;
    if (search) {
      for (final link in row.querySelectorAll('a[href]')) {
        final u = base.resolve(link.attributes['href']!);
        if (u.path == '/forum/forum.php' &&
            u.queryParameters['mod'] == 'forumdisplay') {
          board = JavbusForumParser.board(u.queryParameters['fid']);
        }
      }
    }
    if (board == null) return null;
    final category = JavbusForumParser.category(
      text(row.querySelector('.post_infolist_tit em a,th em a')),
    );
    final authorNode = row.querySelector(
      '.author a,.by cite a,.xg1 a[href*="space"]',
    );
    final author = text(authorNode);
    final dateNode = row.querySelector('.dateline,.by em span,.by em a');
    final date =
        dateNode?.attributes['title'] ??
        dateNode?.querySelector('[title]')?.attributes['title'] ??
        text(dateNode);
    final images = <ForumImage>[];
    for (final img in row.querySelectorAll(
      '.post_infolist_img img,img[src*="/thumbs/"],img[file*="/thumbs/"]',
    )) {
      final u = mediaUri(
        base,
        img.attributes['file'] ??
            img.attributes['data-src'] ??
            img.attributes['src'],
      );
      if (u != null && !images.any((i) => i.url == u.toString())) {
        images.add(ForumImage(u.toString()));
      }
    }
    return CatalogItem(
      id: postId(uri)!,
      kind: ContentKind.post,
      title: title,
      subtitle: [
        board.label,
        if (author.isNotEmpty) author,
        if (date.isNotEmpty) date,
      ].join(' · '),
      body: search ? text(row.querySelector('.pbw')) : '',

      board: board,
      authorAvatarUrl: avatar(row, base),
      authorId: userId(authorNode, base),
      category: category.isEmpty ? null : category,
      pinned:
          row.id.startsWith('stickthread_') ||
          row.querySelector('img[id^="stickthread_"]') != null ||
          (row.querySelector('img[id^="stickthread"]') != null),
      tags: [
        if (text(row.querySelector('.views')).isNotEmpty)
          '浏览 ${text(row.querySelector('.views'))}',
        if (text(row.querySelector('.reply')).isNotEmpty)
          '回复 ${text(row.querySelector('.reply'))}',
      ],
      pageUrl: threadUri(postId(uri)!).toString(),
      images: images,
    );
  }

  static ContentPage listing(JavbusPage page, FeedQuery query, int index) {
    check(page);
    if (!matchesBoard(page.uri, query)) {
      throw const CatalogFailure('网站返回了其他论坛列表');
    }
    final nodes = page.document.querySelectorAll(
      'tbody[id^="normalthread_"],tbody[id^="stickthread_"]',
    );
    final result = <String, CatalogItem>{};
    for (final row in nodes) {
      final item = listingItem(row, page.uri, query.board);
      if (item == null) throw const CatalogFailure('帖子条目未能完整读取，请重试');
      if (item.pinned != query.pinnedOnly) continue;
      if (!item.pinned &&
          query.filter != null &&
          item.category != query.filter) {
        throw const CatalogFailure('网站未返回所选分类，已有内容已保留');
      }
      result[item.id] = item;
    }
    if (nodes.isEmpty &&
        !RegExp(r'沒有|没有|暫無|暂无|尚無|尚无')
            .hasMatch(page.document.querySelector('#threadlist')?.text ?? '')) {
      throw const CatalogFailure('未能识别帖子列表，请重试');
    }
    Uri? n;
    if (!query.pinnedOnly) {
      final raw = page.document
          .querySelector('.pg a.nxt,.pg a[rel="next"],a#next')
          ?.attributes['href'];
      if (raw != null && raw.isNotEmpty && raw != '#') {
        var candidate = page.uri.resolve(raw);
        if (candidate.queryParametersAll.values.any(
          (values) => values.toSet().length > 1,
        )) {
          throw const CatalogFailure('论坛分页条件冲突，已有内容已保留');
        }
        final parameters = Map<String, String>.from(candidate.queryParameters);
        // The site's pager drops sorting (and sometimes category) parameters.
        // Inherit only missing, already verified context; reject explicit changes.
        if (candidate.path == page.uri.path &&
            parameters['fid'] == page.uri.queryParameters['fid']) {
          for (final key in [
            'orderby',
            'filter',
            'typeid',
            'dateline',
            'digest',
            'specialtype',
          ]) {
            if (!parameters.containsKey(key) &&
                page.uri.queryParameters.containsKey(key)) {
              parameters[key] = page.uri.queryParameters[key]!;
            }
          }
          candidate = candidate.replace(queryParameters: parameters);
        }
        if (!matchesBoard(candidate, query) ||
            candidate == page.uri ||
            (int.tryParse(candidate.queryParameters['page'] ?? '') ?? 0) <=
                (int.tryParse(page.uri.queryParameters['page'] ?? '1') ?? 1)) {
          throw const CatalogFailure('论坛分页信息异常，已有内容已保留');
        }
        n = candidate;
      }
    }
    return ContentPage(
      result.values.toList(),
      n == null ? null : index + 1,
      nextUrl: n,
    );
  }

  static bool matchesSearch(Uri uri, {String? searchId}) =>
      JavbusClient.isSiteUri(uri) &&
      uri.path == '/forum/search.php' &&
      uri.queryParameters['mod'] == 'forum' &&
      RegExp(r'^\d+$').hasMatch(uri.queryParameters['searchid'] ?? '') &&
      (searchId == null || uri.queryParameters['searchid'] == searchId);
  static ContentPage search(JavbusPage page, int index, {String? searchId}) {
    check(page);
    if (index == 0 &&
        searchId == null &&
        JavbusClient.isSiteUri(page.uri) &&
        page.uri.path == '/forum/search.php' &&
        page.uri.queryParameters['mod'] == 'forum' &&
        RegExp(
          r'没有找到匹配|沒有找到匹配|未找到.{0,8}结果|未找到.{0,8}結果',
        ).hasMatch(page.document.querySelector('#messagetext')?.text ?? '')) {
      return const ContentPage([], null);
    }
    if (!matchesSearch(page.uri, searchId: searchId)) {
      throw const CatalogFailure('搜索结果已失效，请重新提交搜索');
    }
    final nodes = page.document.querySelectorAll(
      '#threadlist li.pbw,#threadlist .slst li,.slst li.pbw',
    );
    final items = <String, CatalogItem>{};
    for (final row in nodes) {
      final item = listingItem(row, page.uri, null, search: true);
      if (item == null) throw const CatalogFailure('搜索结果未能完整读取，请重新搜索');
      items[item.id] = item;
    }
    if (nodes.isEmpty &&
        !RegExp(r'沒有|没有|未找到|沒有找到|找不到|0.{0,8}(?:结果|結果)')
            .hasMatch(page.document.body?.text ?? '')) {
      throw const CatalogFailure('未能识别搜索结果，请重试');
    }
    final n = next(
      page,
      (u) => matchesSearch(u, searchId: page.uri.queryParameters['searchid']),
    );
    return ContentPage(
      items.values.toList(),
      n == null ? null : index + 1,
      nextUrl: n,
    );
  }

  static List<ForumBlock> content(
    Element message,
    Uri base, {
    bool preserveTables = true,
    int sourceOffset = 0,
    int tableDepth = 0,
    bool inheritedBold = false,
    bool inheritedQuote = false,
    int? inheritedQuoteId,
  }) {
    final result = <ForumBlock>[];
    var sourceIndex = sourceOffset;
    var spans = <ForumInline>[];
    var quoted = inheritedQuote;
    int? quoteId = inheritedQuoteId;
    var quoteCount = 0;
    void flush() {
      while (spans.isNotEmpty && spans.first.text.trimLeft().isEmpty) {
        spans.removeAt(0);
      }
      while (spans.isNotEmpty && spans.last.text.trimRight().isEmpty) {
        spans.removeLast();
      }
      if (spans.isNotEmpty) {
        final first = spans.first;
        spans[0] = ForumInline(
          first.text.trimLeft(),
          link: first.link,
          magnet: first.magnet,
          bold: first.bold,
        );
        final last = spans.last;
        spans[spans.length - 1] = ForumInline(
          last.text.trimRight(),
          link: last.link,
          magnet: last.magnet,
          bold: last.bold,
        );
        result.add(
          ForumBlock(
            spans: List.of(spans),
            quoted: quoted,
            quoteId: quoteId,
            sourceIndex: sourceIndex++,
          ),
        );
      }
      spans = [];
    }

    void walk(
      Node n, {
      Uri? link,
      String? magnet,
      bool bold = false,
      int depth = 0,
    }) {
      if (depth > 64) throw const CatalogFailure('帖子内容结构异常，请重试');
      if (n is Text) {
        final value = n.text.replaceAll(RegExp(r'[\t\r\n ]+'), ' ');
        if (value.isNotEmpty) {
          if (link != null || magnet != null) {
            spans.add(
              ForumInline(value, link: link, magnet: magnet, bold: bold),
            );
          } else {
            var start = 0;
            for (final part in downloadLinkRanges(value)) {
              if (part.start > start) {
                spans.add(
                  ForumInline(value.substring(start, part.start), bold: bold),
                );
              }
              spans.add(ForumInline(part.link, magnet: part.link, bold: bold));
              start = part.end;
            }
            if (start < value.length) {
              spans.add(ForumInline(value.substring(start), bold: bold));
            }
          }
        }
        return;
      }
      if (n is! Element) return;
      if ({
            'script',
            'style',
            'input',
            'button',
            'noscript',
          }.contains(n.localName) ||
          n.classes.contains('pstatus') ||
          n.classes.contains('aimg_tip')) {
        return;
      }
      if (n.localName == 'br') {
        flush();
        return;
      }
      if (n.localName == 'table' && preserveTables && tableDepth < 4) {
        flush();
        final start = sourceIndex;
        final rows = <List<ForumTableCell>>[];
        var cellCount = 0;
        for (final row
            in n
                .querySelectorAll('tr')
                .where(
                  (row) =>
                      row.parent?.localName == 'table' ||
                      row.parent?.parent == n,
                )) {
          final cells = <ForumTableCell>[];
          for (final cell in row.children.where(
            (cell) => {'td', 'th'}.contains(cell.localName),
          )) {
            if (++cellCount > 2048) {
              throw const CatalogFailure('帖子表格过大，请在网页查看');
            }
            final blocks = content(
              cell,
              base,
              sourceOffset: sourceIndex,
              tableDepth: tableDepth + 1,
              inheritedBold: bold,
              inheritedQuote: quoted,
              inheritedQuoteId: quoteId,
            );
            // Count the old text/image stream, not the new table wrapper.
            sourceIndex += content(cell, base, preserveTables: false).length;
            int span(String key) =>
                (int.tryParse(cell.attributes[key] ?? '') ?? 1).clamp(1, 16);
            cells.add(
              ForumTableCell(
                blocks,
                columns: span('colspan'),
                rows: span('rowspan'),
              ),
            );
          }
          if (cells.isNotEmpty) rows.add(cells);
        }
        if (rows.isNotEmpty) {
          final legacyCount = content(n, base, preserveTables: false).length;
          result.add(
            ForumBlock(
              table: ForumTable(rows),
              quoted: quoted,
              quoteId: quoteId,
              sourceIndex: start,
              sourceSpan: legacyCount,
            ),
          );
          sourceIndex = start + legacyCount;
        }
        return;
      }
      if (n.localName == 'img') {
        if (n.attributes.containsKey('smilieid') ||
            (n.attributes['src'] ?? '').contains('/smiley/')) {
          final alt = n.attributes['alt'];
          if (alt != null) spans.add(ForumInline(alt));
          return;
        }
        final u = mediaUri(
          base,
          n.attributes['zoomfile'] ??
              n.attributes['file'] ??
              n.attributes['data-src'] ??
              n.attributes['src'],
        );
        if (u == null) return;
        flush();
        double? dimension(String name) {
          final css = RegExp(
            r'(?:^|;)\s*' + name + r'\s*:\s*([0-9]+(?:\.[0-9]+)?)px\s*(?:;|$)',
            caseSensitive: false,
          );
          final raw =
              n.attributes[name] ??
              css.firstMatch(n.attributes['style'] ?? '')?.group(1) ??
              '';
          final value = double.tryParse(
            raw.replaceFirst(RegExp(r'px\s*$'), ''),
          );
          return value != null && value.isFinite && value > 0 && value <= 100000
              ? value
              : null;
        }

        final width = dimension('width'), height = dimension('height');
        result.add(
          ForumBlock(
            image: ForumImage(
              u.toString(),
              width: width,
              height: height,
              aspectRatio: width != null && height != null && height > 0
                  ? width / height
                  : 1.5,
            ),
            quoted: quoted,
            quoteId: quoteId,
            sourceIndex: sourceIndex++,
            imageLink: link ?? (magnet == null ? null : Uri.tryParse(magnet)),
          ),
        );
        return;
      }
      final boundary = {
        'p',
        'div',
        'table',
        'tr',
        'li',
        'blockquote',
        'h1',
        'h2',
        'h3',
        'pre',
      }.contains(n.localName);
      if (boundary) flush();
      final previous = quoted;
      final previousQuoteId = quoteId;
      if (n.localName == 'blockquote' || n.classes.contains('quote')) {
        if (!quoted) quoteId = ++quoteCount;
        quoted = true;
      }
      final rawLink = n.localName == 'a' ? n.attributes['href'] : null;
      final nextMagnet = n.localName == 'a'
          ? (rawLink != null && isDownloadLink(rawLink) ? rawLink : null)
          : magnet;
      // Quoted source headers are context, not an exit to the website.
      final sourceHeader =
          quoted &&
          n.localName == 'a' &&
          (RegExp(r'發表於|发表于|發表于|发表於').hasMatch(n.text) ||
              Uri.tryParse(rawLink ?? '')?.queryParameters['goto'] ==
                  'findpost');
      final nextLink = sourceHeader
          ? null
          : n.localName == 'a'
          ? webUri(base, rawLink)
          : link;
      for (final child in n.nodes) {
        walk(
          child,
          link: nextLink,
          magnet: nextMagnet,
          bold: bold || {'b', 'strong'}.contains(n.localName),
          depth: depth + 1,
        );
      }
      if (boundary) flush();
      quoted = previous;
      quoteId = previousQuoteId;
    }

    walk(message, bold: inheritedBold);
    flush();
    return result;
  }

  static bool matchesComments(Uri u, String id, String pid) =>
      JavbusClient.isSiteUri(u) &&
      u.path == '/forum/forum.php' &&
      u.queryParameters['mod'] == 'misc' &&
      u.queryParameters['action'] == 'commentmore' &&
      u.queryParameters['tid'] == id.split(':').last &&
      u.queryParameters['pid'] == pid;
  static Uri? commentNext(Element root, Uri base, String id, String pid) {
    for (final a in root.querySelectorAll('a[href],a[onclick]')) {
      final href = a.attributes['href'];
      final raw = href != null && href != '#' && !href.startsWith('javascript:')
          ? href
          : RegExp(r'''ajaxget\(['"]([^'"]+)''')
                .firstMatch(a.attributes['onclick'] ?? '')
                ?.group(1);
      if (raw == null) continue;
      final u = webUri(base, raw);
      if (u == null || !matchesComments(u, id, pid)) continue;
      final n = int.tryParse(u.queryParameters['page'] ?? '1') ?? 1;
      final current = base.queryParameters['action'] == 'commentmore'
          ? int.tryParse(base.queryParameters['page'] ?? '1') ?? 1
          : 0;
      if (n > current &&
          (a.classes.contains('nxt') ||
              RegExp(r'更多|下一|下[頁页]|›').hasMatch(a.text) ||
              a.attributes.containsKey('onclick'))) {
        return u;
      }
    }
    return null;
  }

  static ForumCommentPage parseComments(
    Element root,
    Uri base,
    String id,
    String pid,
  ) {
    final result = <String, ForumComment>{};
    for (final row in root.querySelectorAll('.pstl')) {
      final message = row.querySelector('.psti');
      if (message == null) throw const CatalogFailure('点评未能完整读取，已有点评已保留');
      final inlineAuthor = message.children
          .where(
            (e) =>
                e.localName == 'a' &&
                e.classes.contains('xi2') &&
                e.classes.contains('xw1'),
          )
          .firstOrNull;
      final authorNode =
          row
              .querySelectorAll('.psta a')
              .where((e) => text(e).isNotEmpty)
              .firstOrNull ??
          inlineAuthor;
      final author = authorNode == null
          ? text(row.querySelector('.psta'))
          : text(authorNode);
      final clone = message.clone(true);
      if (inlineAuthor != null) {
        clone.children
            .where(
              (e) =>
                  e.localName == 'a' &&
                  e.attributes['href'] == inlineAuthor.attributes['href'] &&
                  e.classes.contains('xi2') &&
                  e.classes.contains('xw1'),
            )
            .firstOrNull
            ?.remove();
      }
      final timeNode = clone.querySelector('.xg1,.xg2');
      final time =
          timeNode?.attributes['title'] ??
          timeNode?.querySelector('[title]')?.attributes['title'] ??
          text(timeNode);
      for (final e in clone.querySelectorAll('.xg1,.xg2')) {
        e.remove();
      }
      final blocks = content(clone, base);
      final body = blocks
          .expand((b) => b.leaves)
          .expand((b) => b.spans)
          .map((s) => s.text)
          .join('\n')
          .trim();
      final key = row.id.isNotEmpty ? row.id : '$pid:$author:$time:$body';
      result[key] = ForumComment(
        id: key,
        author: author.isEmpty ? '匿名用户' : author,
        body: body,
        time: time.isEmpty ? null : time,
        content: blocks,
        avatarUrl: avatar(row.querySelector('.psta'), base),
        authorId:
            userId(authorNode, base) ??
            userId(row.querySelector('.psta'), base),
      );
    }
    return ForumCommentPage(
      result.values.toList(),
      next: commentNext(root, base, id, pid),
    );
  }

  static ForumCommentPage comments(JavbusPage page, String id, String pid) {
    check(page);
    if (!matchesComments(page.uri, id, pid)) {
      throw const CatalogFailure('点评分页与当前楼层不匹配');
    }
    final raw = page.source ?? '';
    final cdata = RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>')
        .allMatches(raw)
        .map((m) => m.group(1)!)
        .join();
    final root = cdata.isEmpty
        ? page.document.body!
        : html.parseFragment(cdata);
    final element = root is Element ? root : Element.tag('div')
      ..nodes.addAll(root.nodes.toList());
    final result = parseComments(element, page.uri, id, pid);
    if (result.items.isEmpty &&
        !RegExp(r'沒有|没有|暫無|暂无|尚無|尚无').hasMatch(element.text)) {
      throw const CatalogFailure('未能识别点评列表，请重试');
    }
    return result;
  }

  static Uri? _authorOnly(JavbusPage page, String id, String? firstAuthor) {
    final selected = page.uri.queryParameters['authorid'];
    if (selected != null && RegExp(r'^[1-9]\d*$').hasMatch(selected)) {
      return page.uri;
    }
    final links = [
      ...page.document.querySelectorAll(
        '.nthread_other .authi a[href*="authorid"]',
      ),
      if (firstAuthor != null)
        ...page.document.querySelectorAll('a[href*="authorid"]'),
    ];
    for (final a in links) {
      final u = webUri(page.uri, a.attributes['href']);
      final author = u?.queryParameters['authorid'];
      if (u != null &&
          postId(u) == id &&
          author != null &&
          RegExp(r'^[1-9]\d*$').hasMatch(author) &&
          (a.parent?.classes.contains('authi') == true &&
                  a.parent?.parent?.classes.contains('nthread_other') == true ||
              author == firstAuthor)) {
        return u;
      }
    }
    return null;
  }

  static ForumThreadPage thread(
    JavbusPage page,
    String id, {
    Duration? timeOffset,
  }) {
    check(page);
    if (postId(page.uri) != id) throw const CatalogFailure('网站返回了其他帖子');
    final title = text(page.document.querySelector('#thread_subject,h1.ts'));
    ForumBoard? currentBoard;
    for (final a in page.document.querySelectorAll(
      '#pt a[href],.bm_h a[href]',
    )) {
      final u = page.uri.resolve(a.attributes['href']!);
      if (u.path == '/forum/forum.php' &&
          u.queryParameters['mod'] == 'forumdisplay') {
        currentBoard = board(u.queryParameters['fid']) ?? currentBoard;
      }
    }
    if (title.isEmpty || currentBoard == null) {
      throw const CatalogFailure('未能识别帖子资料，请重试');
    }
    final floors = <ForumReply>[];
    final timeAnchors = <(String, String)>[];
    final posts = page.document
        .querySelectorAll('[id^="post_"]')
        .where((p) => RegExp(r'^post_\d+$').hasMatch(p.id));
    for (final post in posts) {
      final pid = post.id.substring(5);
      final message = post.querySelector('.t_f');
      final locked = post.querySelector('.locked');
      if (message == null && locked == null) {
        throw const CatalogFailure('楼层内容未能完整读取，已有内容已保留');
      }
      final firstPost = post.classes.contains('nthread_firstpostbox');
      final authorNode =
          post.querySelector(
            '.authi .xw1,.authi a[href*="space"],.pi .authi a',
          ) ??
          (firstPost
              ? page.document.querySelector('.nthread_other .authi a.au')
              : null);
      final author = text(authorNode);
      final date =
          post.querySelector('#authorposton$pid,#authorposton_$pid') ??
          (firstPost
              ? page.document.querySelector('.nthread_other .authi > span.mr10')
              : null);
      final dateText =
          date?.attributes['title'] ??
          date?.querySelector('[title]')?.attributes['title'] ??
          text(date);
      if (dateText.isNotEmpty) timeAnchors.add((dateText, text(date)));
      final floorText = text(post.querySelector('[id^="postnum"]'));
      final number =
          int.tryParse(RegExp(r'\d+').firstMatch(floorText)?.group(0) ?? '') ??
          (RegExp(r'樓主|楼主').hasMatch(floorText) ||
                  post.classes.contains('nthread_firstpostbox')
              ? 1
              : null);
      final comment = post.querySelector('#comment_$pid');
      final comments = comment == null
          ? const ForumCommentPage([])
          : parseComments(post, page.uri, id, pid);
      final blocks = content(message ?? locked!, page.uri);
      final signature = post.querySelector('.sign');
      floors.add(
        ForumReply(
          id: pid,
          author: author.isEmpty ? '作者信息未提供' : author,
          body: blocks
              .expand((b) => b.leaves)
              .expand((b) => b.spans)
              .map((s) => s.text)
              .join('\n'),
          floor: number,
          time: dateText.isEmpty ? null : dateText,
          content: blocks,
          pageUri: page.uri,
          comments: comments.items,
          commentNext: comments.next,
          commentTotal: comments.total,
          avatarUrl:
              avatar(post, page.uri) ??
              (firstPost
                  ? avatar(
                      page.document.querySelector('.nthread_other'),
                      page.uri,
                    )
                  : null) ??
              userAvatar(userId(authorNode, page.uri), page.document, page.uri),
          authorId: userId(authorNode, page.uri),
          signature: signature == null
              ? const []
              : content(signature, page.uri),
        ),
      );
    }
    if (floors.isEmpty) throw const CatalogFailure('未能读取帖子楼层，请重试');
    final publisherNode = page.document.querySelector(
      '.nthread_other .authi a.au',
    );
    final publisher = text(publisherNode);
    final published = text(
      page.document.querySelector('.nthread_other .authi > span.mr10'),
    );
    final firstFloor = floors.where((f) => f.floor == 1).firstOrNull;
    final item = CatalogItem(
      id: id,
      kind: ContentKind.post,
      title: title,
      subtitle: [
        currentBoard.label,
        if (publisher.isNotEmpty)
          publisher
        else if (firstFloor != null)
          firstFloor.author,
        if (published.isNotEmpty)
          published
        else if (firstFloor?.time != null)
          firstFloor!.time!,
      ].join(' · '),
      body: '',

      board: currentBoard,
      authorId: userId(publisherNode, page.uri) ?? firstFloor?.authorId,
      pageUrl: threadUri(id).toString(),
    );
    return ForumThreadPage(
      item,
      floors,
      next: next(
        page,
        (u) =>
            postId(u) == id &&
            u.queryParameters['authorid'] ==
                page.uri.queryParameters['authorid'],
      ),
      authorOnly: _authorOnly(page, id, firstFloor?.authorId),
      uri: page.uri,
      serverTime: page.serverTime,
      timeOffset: ForumTime.offset(
        page.serverTime,
        timeAnchors,
        previous: timeOffset,
      ),
    );
  }
}
