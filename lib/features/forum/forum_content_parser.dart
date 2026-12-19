part of 'javbus_forum_parser.dart';

abstract final class _ForumContentParser {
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
        final u = JavbusForumParser.mediaUri(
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
          ? JavbusForumParser.webUri(base, rawLink)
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
}
