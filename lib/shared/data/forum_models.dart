enum ForumBoard {
  discussion(2, '讨论', ['交流', '日本', '韩国', '欧美', '国产', '动漫游戏', '性息', '字幕']),
  help(36, '互助', ['带带我', '上车中', '已上车']),
  suggestions(37, '网站建议', []);

  const ForumBoard(this.id, this.label, this.filters);
  final int id;
  final String label;
  final List<String> filters;
}

enum ForumOrder {
  published('最新发表'),
  updated('最新回复');

  const ForumOrder(this.label);
  final String label;
}

class ForumPreference {
  const ForumPreference({this.filter, this.order = ForumOrder.published});
  final String? filter;
  final ForumOrder order;
}

class ForumComment {
  const ForumComment({
    required this.id,
    required this.author,
    required this.body,
    this.replyTo,
    this.time,
    this.content = const [],
    this.avatarUrl,
    this.authorId,
  });
  final String id;
  final String author;
  final String body;
  final String? replyTo;
  final String? time;
  final List<ForumBlock> content;
  final String? avatarUrl, authorId;
}

class ForumReply {
  const ForumReply({
    required this.id,
    required this.author,
    required this.body,
    required this.floor,
    this.comments = const [],
    this.time,
    this.content = const [],
    this.pageUri,
    this.commentNext,
    this.commentTotal,
    this.avatarUrl,
    this.authorId,
    this.signature = const [],
  });
  ForumReply withFloor(int? number) => ForumReply(
    id: id,
    author: author,
    body: body,
    floor: number,
    comments: comments,
    time: time,
    content: content,
    pageUri: pageUri,
    commentNext: commentNext,
    commentTotal: commentTotal,
    avatarUrl: avatarUrl,
    authorId: authorId,
    signature: signature,
  );

  final String id;
  final String author;
  final String body;
  final int? floor;
  final List<ForumComment> comments;
  final String? time;
  final List<ForumBlock> content;
  final Uri? pageUri, commentNext;
  final int? commentTotal;
  final String? avatarUrl, authorId;
  final List<ForumBlock> signature;
}

class ForumImage {
  const ForumImage(this.url, {this.thumbnail, this.aspectRatio = 1.5});
  final String url;
  final String? thumbnail;
  final double aspectRatio;
}

class ForumInline {
  const ForumInline(this.text, {this.link, this.magnet, this.bold = false});
  final String text;
  final Uri? link;
  final String? magnet;
  final bool bold;
}

class ForumBlock {
  const ForumBlock({
    this.spans = const [],
    this.image,
    this.quoted = false,
    this.quoteId,
  });
  final List<ForumInline> spans;
  final ForumImage? image;
  final bool quoted;
  final int? quoteId;
}

class ForumDraft {
  const ForumDraft({
    this.title = '',
    this.body = '',
    this.category,
    this.postId,
    this.parent,
    this.replyTo,
    this.boardId,
    this.operation,
    this.pageUrl,
  });
  final String? postId, parent, replyTo;
  final String? operation, pageUrl;
  final int? boardId;
  final String title;
  final String body;
  final String? category;
  bool get isEmpty => title.trim().isEmpty && body.trim().isEmpty;
  Map<String, Object?> toJson() => {
    'postId': postId,
    'parent': parent,
    'replyTo': replyTo,
    'boardId': boardId,
    'title': title,
    'body': body,
    'category': category,
    'operation': operation,
    'pageUrl': pageUrl,
  };
  factory ForumDraft.fromJson(Map<String, dynamic> json) => ForumDraft(
    postId: json['postId'] as String?,
    parent: json['parent'] as String?,
    replyTo: json['replyTo'] as String?,
    boardId: json['boardId'] as int?,
    title: json['title'] is String ? json['title'] as String : '',
    body: json['body'] is String ? json['body'] as String : '',
    category: json['category'] is String ? json['category'] as String : null,
    operation: json['operation'] as String?,
    pageUrl: json['pageUrl'] as String?,
  );
}
