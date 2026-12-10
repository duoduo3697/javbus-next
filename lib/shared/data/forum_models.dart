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
  published('最新发表', 'dateline'),
  updated('最新回复', 'lastpost'),
  replies('回复最多', 'replies'),
  views('浏览最多', 'views');

  const ForumOrder(this.label, this.siteValue);
  final String label, siteValue;
}

enum ForumActivity {
  all('全部时间', null),
  day('近一天', 86400),
  week('近一周', 604800),
  month('近一个月', 2592000),
  quarter('近三个月', 7948800);

  const ForumActivity(this.label, this.seconds);
  final String label;
  final int? seconds;
}

class ForumPreference {
  const ForumPreference({
    this.filter,
    this.order = ForumOrder.published,
    this.activity = ForumActivity.all,
    this.digestOnly = false,
    this.pollsOnly = false,
  });
  final String? filter;
  final ForumOrder order;
  final ForumActivity activity;
  final bool digestOnly, pollsOnly;
  int get extraCount =>
      (activity != ForumActivity.all ? 1 : 0) +
      (digestOnly ? 1 : 0) +
      (pollsOnly ? 1 : 0);
  int get activeCount =>
      extraCount +
      (filter != null ? 1 : 0) +
      (order != ForumOrder.published ? 1 : 0);
  Object get signature => (filter, order, activity, digestOnly, pollsOnly);
  ForumPreference copyWith({
    String? filter,
    bool clearFilter = false,
    ForumOrder? order,
    ForumActivity? activity,
    bool? digestOnly,
    bool? pollsOnly,
  }) => ForumPreference(
    filter: clearFilter ? null : filter ?? this.filter,
    order: order ?? this.order,
    activity: activity ?? this.activity,
    digestOnly: digestOnly ?? this.digestOnly,
    pollsOnly: pollsOnly ?? this.pollsOnly,
  );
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
  const ForumImage(
    this.url, {
    this.thumbnail,
    this.aspectRatio = 1.5,
    this.localPath,
    this.width,
    this.height,
  });
  final String? localPath;
  final String url;
  final String? thumbnail;
  final double aspectRatio;
  final double? width, height;
}

class ForumInline {
  const ForumInline(this.text, {this.link, this.magnet, this.bold = false});
  final String text;
  final Uri? link;
  // Legacy snapshot field name; also carries validated ed2k/thunder links.
  final String? magnet;
  final bool bold;
}

class ForumBlock {
  const ForumBlock({
    this.spans = const [],
    this.image,
    this.quoted = false,
    this.quoteId,
    this.table,
    this.sourceIndex,
    this.sourceSpan = 1,
    this.imageLink,
  });
  final List<ForumInline> spans;
  final ForumImage? image;
  final bool quoted;
  final int? quoteId;
  final ForumTable? table;
  // Index in the former flattened content, retained across cache upgrades.
  final int? sourceIndex;
  final int sourceSpan;
  final Uri? imageLink;

  Iterable<ForumBlock> get leaves sync* {
    if (table case final value?) {
      for (final row in value.rows) {
        for (final cell in row) {
          yield* cell.blocks.expand((b) => b.leaves);
        }
      }
    } else {
      yield this;
    }
  }
}

class ForumTable {
  const ForumTable(this.rows);
  final List<List<ForumTableCell>> rows;

  List<({ForumBlock image, List<ForumBlock> text})>? get indexItems {
    final items = <({ForumBlock image, List<ForumBlock> text})>[];
    for (final row in rows) {
      if (row.length.isOdd) return null;
      for (var i = 0; i < row.length; i += 2) {
        final picture = row[i], label = row[i + 1];
        if (picture.columns != 1 ||
            picture.rows != 1 ||
            label.columns != 1 ||
            label.rows != 1) {
          return null;
        }
        if (picture.blocks.isEmpty && label.blocks.isEmpty) continue;
        if (picture.blocks.length != 1 ||
            picture.blocks.single.image == null ||
            label.blocks.isEmpty ||
            label.blocks.any(
              (b) => b.image != null || b.table != null || b.spans.isEmpty,
            ) ||
            !label.blocks.expand((b) => b.spans).any((s) => s.link != null)) {
          return null;
        }
        items.add((image: picture.blocks.single, text: label.blocks));
      }
    }
    return items.length > 1 ? items : null;
  }
}

class ForumTableCell {
  const ForumTableCell(this.blocks, {this.columns = 1, this.rows = 1});
  final List<ForumBlock> blocks;
  final int columns, rows;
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
