import '../../shared/data/forum_models.dart';
import '../../shared/data/magnet_link.dart';
import '../../shared/data/download_link.dart';

class ForumMagnet {
  const ForumMagnet(this.link, this.source, {this.name});
  final String link, source;
  final String? name;
  bool get isHashCandidate => btHashValue(link) != null;
  String get type => isHashCandidate
      ? '疑似 BT 哈希'
      : isEd2kLink(link)
      ? '电驴链接'
      : isThunderLink(link)
      ? '迅雷专链'
      : '磁力链接';
}

List<ForumMagnet> collectForumMagnets(
  List<ForumReply> floors, {
  Map<String, List<ForumComment>> comments = const {},
}) {
  final links = <String, ForumMagnet>{};
  void add(String link, String source, [String? label]) {
    if (!isDownloadLink(link)) return;
    final name = isMagnetLink(link)
        ? Uri.parse(link).queryParameters['dn']
        : null;
    final title = name?.trim().isNotEmpty == true
        ? name
        : label?.trim().isNotEmpty == true && !isDownloadLink(label!.trim())
        ? label.trim()
        : null;
    links.putIfAbsent(link, () => ForumMagnet(link, source, name: title));
  }

  void blocks(List<ForumBlock> content, String source) {
    for (final block in content.expand((b) => b.leaves)) {
      final link = block.imageLink?.toString();
      if (link != null && isDownloadLink(link)) add(link, source);
    }
    for (final span in content.expand((b) => b.leaves).expand((b) => b.spans)) {
      if (span.magnet != null) {
        add(span.magnet!, source, span.text);
      } else {
        for (final part in downloadLinkRanges(span.text)) {
          add(part.link, source);
        }
      }
    }
    final text = content
        .expand((b) => b.leaves)
        .map(
          (b) => b.spans
              .map((s) => s.magnet == null && s.link == null ? s.text : ' ')
              .join(),
        )
        .join('\n');
    for (final hash in btHashCandidates(text)) {
      links.putIfAbsent(hash.toUpperCase(), () => ForumMagnet(hash, source));
    }
  }

  for (final floor in floors) {
    final source = floor.floor == null ? '来源楼层未提供' : '来自 #${floor.floor} 楼';
    blocks(floor.content, source);
    if (floor.content.isEmpty) {
      for (final part in downloadLinkRanges(floor.body)) {
        add(part.link, source);
      }
      for (final hash in btHashCandidates(floor.body)) {
        links.putIfAbsent(hash.toUpperCase(), () => ForumMagnet(hash, source));
      }
    }
    for (final comment in comments[floor.id] ?? floor.comments) {
      blocks(comment.content, '$source点评');
      if (comment.content.isEmpty) {
        for (final part in downloadLinkRanges(comment.body)) {
          add(part.link, '$source点评');
        }
        for (final hash in btHashCandidates(comment.body)) {
          links.putIfAbsent(
            hash.toUpperCase(),
            () => ForumMagnet(hash, '$source点评'),
          );
        }
      }
    }
  }
  return links.values.toList();
}
