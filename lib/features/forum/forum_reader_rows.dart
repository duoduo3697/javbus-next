part of 'remote_post_reader.dart';

class _Entry {
  const _Entry(this.floor, this.block, this.content, {this.quote = const []});
  final ForumReply floor;
  final int block;
  final ForumBlock? content;
  final List<ForumBlock> quote;
  String get key => quote.isNotEmpty
      ? '${floor.id}:quote:$block'
      : content?.table?.indexItems != null &&
            content!.sourceSpan == content!.leaves.length
      ? '${floor.id}:table:$block'
      : '${floor.id}:$block';
}

extension _ReaderEntries on RemotePostReaderState {
  bool _timeInHeader(ForumReply floor) =>
      floor.floor != 1 && floor.time != null && floor.content.length <= 1;

  List<_Entry> _entries() {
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
    return entries;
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

  Iterable<_Entry> _readingEntries() sync* {
    for (final entry in _entries()) {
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
