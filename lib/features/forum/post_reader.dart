import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import '../profile/profile_repository.dart';
import 'remote_post_reader.dart';

class PostPage extends StatelessWidget {
  const PostPage({
    super.key,
    required this.id,
    this.replyId,
    this.summary,
    this.pageUrl,
    this.fromFavorites = false,
  });
  final Uri? pageUrl;
  final String? replyId;
  final CatalogItem? summary;
  final String id;
  final bool fromFavorites;
  @override
  Widget build(BuildContext context) => PostReader(
    id: id,
    summary: summary,
    initialReplyId: replyId,
    initialPageUrl: pageUrl,
    fromFavorites: fromFavorites,
  );
}

class PostReader extends ConsumerStatefulWidget {
  const PostReader({
    super.key,
    required this.id,
    this.initialReplyId,
    this.summary,
    this.paneActions,
    this.showBoard = true,
    this.initialPageUrl,
    this.fromFavorites = false,
  });
  final Uri? initialPageUrl;
  final CatalogItem? summary;
  final List<Widget>? paneActions;
  final bool showBoard;
  final String id;
  final bool fromFavorites;
  final String? initialReplyId;
  @override
  ConsumerState<PostReader> createState() => PostReaderState();
}

class PostReaderState extends ConsumerState<PostReader> {
  var remoteKey = GlobalKey<RemotePostReaderState>();
  String? identityKey;
  Future<void> saveReadingPosition() async =>
      remoteKey.currentState?.saveReadingPosition();

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    if (id.startsWith('javbus:post:')) {
      final identity = ref.watch(profileProvider).asData?.value;
      final key =
          '$id:${identity?.owner}:${identity?.sessionValid}:${widget.initialReplyId}:${widget.initialPageUrl}';
      if (identityKey != key) {
        identityKey = key;
        remoteKey = GlobalKey<RemotePostReaderState>();
      }
      return RemotePostReader(
        key: remoteKey,
        summary: widget.summary,
        paneActions: widget.paneActions,
        showBoard: widget.showBoard,
        id: id,
        initialReplyId: widget.initialReplyId,
        initialPageUrl: widget.initialPageUrl,
        fromFavorites: widget.fromFavorites,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('帖子详情')),
      body: const Center(child: StatusView(message: '帖子已不可用')),
    );
  }
}
