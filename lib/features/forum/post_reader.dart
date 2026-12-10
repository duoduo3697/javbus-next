import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import '../profile/profile_repository.dart';
import 'remote_post_reader.dart';
import 'post_magnet_sheet.dart';

class PostPage extends StatefulWidget {
  const PostPage({super.key, required this.id, this.replyId, this.pageUrl});
  final Uri? pageUrl;
  final String? replyId;
  final String id;
  @override
  State<PostPage> createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> {
  final readerKey = GlobalKey<PostReaderState>();
  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    appBar: AppBar(
      title: const Text('帖子详情'),
      actions: [
        PostMagnetButton(
          onPressed: () => readerKey.currentState?.showMagnets(),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: PostReader(
      key: readerKey,
      id: widget.id,
      initialReplyId: widget.replyId,
      initialPageUrl: widget.pageUrl,
    ),
  );
}

class PostReader extends ConsumerStatefulWidget {
  const PostReader({
    super.key,
    required this.id,
    this.initialReplyId,
    this.initialPageUrl,
  });
  final Uri? initialPageUrl;
  final String id;
  final String? initialReplyId;
  @override
  ConsumerState<PostReader> createState() => PostReaderState();
}

class PostReaderState extends ConsumerState<PostReader> {
  var remoteKey = GlobalKey<RemotePostReaderState>();
  String? identityKey;
  void showMagnets() => remoteKey.currentState?.showMagnets();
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
        id: id,
        initialReplyId: widget.initialReplyId,
        initialPageUrl: widget.initialPageUrl,
      );
    }
    return const Center(child: StatusView(message: '帖子已不可用'));
  }
}
