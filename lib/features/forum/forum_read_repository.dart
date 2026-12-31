import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';

final forumReadRepositoryProvider = Provider<ForumReadRepository?>(
  (ref) => null,
);

/// Only a site message about this exact thread qualifies. A bare 404,
/// permission denial or a missing floor is not evidence of a missing thread.
class MissingForumThread extends CatalogAccessFailure {
  const MissingForumThread()
    : super('原帖暂不可用，可能已被删除或正在审核', kind: CatalogFailureKind.unavailable);
}

enum FavoritePostResult { unavailable }

/// The deadline only enables a manual retry. No request is scheduled.
class ForumSearchLimit extends CatalogFailure {
  ForumSearchLimit(this.retryAt)
    : super('网站限制搜索频率，请稍后再试', kind: CatalogFailureKind.rateLimited);
  final DateTime retryAt;
  static const interval = Duration(seconds: 60);
}

class ForumThreadPage {
  const ForumThreadPage(
    this.item,
    this.floors, {
    this.next,
    required this.uri,
    this.serverTime,
    this.timeOffset,
    this.authorOnly,
  });
  final CatalogItem item;
  final List<ForumReply> floors;
  final Uri? next;
  final Uri uri;
  final DateTime? serverTime;
  final Duration? timeOffset;
  final Uri? authorOnly;
}

class ForumCommentPage {
  const ForumCommentPage(this.items, {this.next, this.total});
  final List<ForumComment> items;
  final Uri? next;
  final int? total;
}

/// Current calibrated clock from this live session, never from disk snapshots.
abstract interface class ForumClock {
  DateTime? get siteNow;
}

abstract interface class ForumReadRepository {
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl});
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  });
  Future<ForumCommentPage> comments(
    String id,
    String pid,
    Uri pageUrl, {
    CancelToken? cancelToken,
  });
  CatalogItem? find(String id);
}
