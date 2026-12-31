part of 'remote_post_reader.dart';

class _Entry {
  _Entry(this.floor, this.block, this.content, {this.quote = const []});
  final ForumReply floor;
  final int block;
  final ForumBlock? content;
  final List<ForumBlock> quote;
  late final String key = quote.isNotEmpty
      ? '${floor.id}:quote:$block'
      : content?.table?.indexItems != null &&
            content!.sourceSpan == content!.leaves.length
      ? '${floor.id}:table:$block'
      : '${floor.id}:$block';
}

class _ReaderRows {
  _ReaderRows(this.floors, this.entries);
  final List<ForumReply> floors;
  final List<_Entry> entries;
  int splitAt(String? origin) => origin == null ? 0 : indexes[origin] ?? 0;
  late final indexes = {
    for (var i = 0; i < entries.length; i++) entries[i].key: i,
  };
}

extension _ReaderEntries on RemotePostReaderState {
  bool _timeInHeader(ForumReply floor) =>
      floor.floor != 1 && floor.time != null && floor.content.length <= 1;

  double _rowGap(List<_Entry> rows, int i) {
    final row = rows[i];
    if (row.block == -2 ||
        row.block == -4 ||
        (row.block == -1 && _timeInHeader(row.floor)) ||
        (i + 1 < rows.length && rows[i + 1].block == -2)) {
      return 8;
    }
    return row.floor.floor == 1 ? 10 : ForumCommentLayout.textGap;
  }

  // A centered viewport always allows offset zero. Keep at least a screen
  // below it, even after a shorter refresh. Padding alone is a lower bound,
  // independent of text scale, unloaded images and collapsed media.
  String? _originFor(_ReaderRows index, int wanted) {
    if (wanted <= 0) return null;
    final rows = index.entries;
    var remaining = MediaQuery.sizeOf(context).longestSide;
    var limit = rows.length;
    while (limit > 0 && remaining > 0) {
      remaining -= _rowGap(rows, --limit);
    }
    final split = math.min(wanted, limit);
    // Avoid splitting for short initial seeks. Once set, the origin must
    // stay stable even if later pages have different row spacing.
    if (split == 0 || (_origin == null && split <= rows.length - limit)) {
      return null;
    }
    return rows[split].key;
  }

  // The controller replaces floors on page/row changes. Comment expansion,
  // image sizing and position saves reuse the same row structure.
  _ReaderRows get _rows {
    final cached = _cachedRows;
    if (cached != null && identical(cached.floors, reader.floors)) {
      return cached;
    }
    final entries = <_Entry>[];
    for (final floor in reader.floors) {
      // The first block of a reply shares its avatar row. Consume it once,
      // retaining the existing header and content keys for saved positions.
      final blocks = _contentEntries(floor, floor.content).iterator;
      if (floor.floor != 1 && blocks.moveNext()) {
        final first = blocks.current;
        entries.add(_Entry(floor, -1, first.content, quote: first.quote));
      } else {
        entries.add(_Entry(floor, -1, null));
      }
      while (blocks.moveNext()) {
        entries.add(blocks.current);
      }
      if (floor.floor != 1 && floor.time != null && !_timeInHeader(floor)) {
        entries.add(_Entry(floor, -4, null));
      }
      if (floor.signature.isNotEmpty) entries.add(_Entry(floor, -3, null));
      entries.add(_Entry(floor, -2, null));
    }
    return _cachedRows = _ReaderRows(reader.floors, entries);
  }

  Iterable<_Entry> _contentEntries(
    ForumReply floor,
    List<ForumBlock> blocks,
  ) sync* {
    for (var i = 0; i < blocks.length;) {
      var end = i + 1;
      if (blocks[i].quoted) {
        while (end < blocks.length &&
            blocks[end].quoted &&
            blocks[end].quoteId == blocks[i].quoteId) {
          end++;
        }
      }
      yield _Entry(
        floor,
        blocks[i].sourceIndex ?? i,
        blocks[i],
        quote: blocks[i].quoted ? blocks.sublist(i, end) : const [],
      );
      i = end;
    }
  }

  // Use the sliver's attached children, including the viewport cache, in
  // document order. A quote or media table may own several reading anchors.
  Iterable<int> _mountedRows(int count) sync* {
    final split = _rows.splitAt(_origin);
    if (split > 0) {
      final earlier = _earlierRows.currentContext?.findRenderObject();
      if (earlier is RenderSliverMultiBoxAdaptor && earlier.attached) {
        // The prefix grows upward from the origin. Read it top to bottom.
        for (
          var child = earlier.lastChild;
          child != null;
          child = earlier.childBefore(child)
        ) {
          final index = split - 1 - earlier.indexOf(child);
          if (index >= 0 && index < count) yield index;
        }
      }
    }
    final list = (split > 0 ? _laterRows : _rowList).currentContext
        ?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor || !list.attached) return;
    for (
      var child = list.firstChild;
      child != null;
      child = list.childAfter(child)
    ) {
      final index = split + list.indexOf(child);
      if (index >= 0 && index < count) yield index;
    }
  }

  Iterable<_Entry> _readingEntries() sync* {
    final rows = _rows.entries;
    for (final i in _mountedRows(rows.length)) {
      final entry = rows[i];
      for (final content
          in entry.quote.isNotEmpty ? entry.quote : [entry.content]) {
        if (content?.table?.indexItems != null &&
            content!.sourceSpan == content.leaves.length) {
          for (final block in content.leaves) {
            if (block.sourceIndex case final index?) {
              yield _Entry(entry.floor, index, block);
            }
          }
        } else {
          yield entry.quote.isEmpty
              ? entry
              : _Entry(
                  entry.floor,
                  content?.sourceIndex ?? entry.block,
                  content,
                );
        }
      }
    }
  }
}
