import '../../shared/data/forum_models.dart';
import '../../shared/data/magnet_link.dart';

class ForumMagnet {
  const ForumMagnet(this.link, this.source, {this.name});
  final String link, source;
  final String? name;
}

List<ForumMagnet> collectForumMagnets(
  List<ForumReply> floors, {
  Map<String, List<ForumComment>> comments = const {},
}) {
  final links = <String, ForumMagnet>{};
  void add(String link, String source, [String? label]) {
    if (!isMagnetLink(link)) return;
    final name = Uri.parse(link).queryParameters['dn'];
    final title = name?.trim().isNotEmpty == true
        ? name
        : label?.trim().isNotEmpty == true &&
              !label!.toLowerCase().startsWith('magnet:')
        ? label.trim()
        : null;
    links.putIfAbsent(link, () => ForumMagnet(link, source, name: title));
  }

  void blocks(List<ForumBlock> content, String source) {
    for (final span in content.expand((b) => b.spans)) {
      if (span.magnet != null) {
        add(span.magnet!, source, span.text);
      } else {
        for (final part in magnetRanges(span.text)) {
          add(part.link, source);
        }
      }
    }
  }

  for (final floor in floors) {
    final source = floor.floor == null ? '来源楼层未提供' : '来自 #${floor.floor} 楼';
    blocks(floor.content, source);
    if (floor.content.isEmpty) {
      for (final part in magnetRanges(floor.body)) {
        add(part.link, source);
      }
    }
    for (final comment in comments[floor.id] ?? floor.comments) {
      blocks(comment.content, '$source点评');
      if (comment.content.isEmpty) {
        for (final part in magnetRanges(comment.body)) {
          add(part.link, '$source点评');
        }
      }
    }
  }
  return links.values.toList();
}
