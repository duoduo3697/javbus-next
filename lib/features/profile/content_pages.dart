import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../forum/forum_editor.dart';
import '../forum/site_post_composer.dart';
import '../forum/forum_drafts.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'my_content_repository.dart';
import 'my_content_list.dart';

class MyContentPage extends ConsumerWidget {
  const MyContentPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => DefaultTabController(
    length: 3,
    child: PageFrame(
      title: '我的内容',
      bottom: centerTabs(['主题', '回复', '点评']),
      child: const MyContentViews(),
    ),
  );
}

class MyContentViews extends ConsumerWidget {
  const MyContentViews({
    super.key,
    this.controller,
    this.nested = false,
    this.localFilms,
  });
  final TabController? controller;
  final bool nested;
  final Widget? localFilms;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(profileProvider).asData?.value;
    return TabBarView(
      controller: controller,
      children: [
        for (final kind in [
          MyContentKind.topic,
          MyContentKind.reply,
          MyContentKind.comment,
        ])
          AccountRequired(
            child: s?.isReal == true
                ? MyContentList(
                    key: ValueKey('${s!.owner}:${s.sessionValid}:${kind.name}'),
                    kind: kind,
                    owner: s.owner,
                    nested: nested,
                  )
                : const SizedBox.shrink(),
          ),
        ?localFilms,
      ],
    );
  }
}

class DraftsPage extends ConsumerWidget {
  const DraftsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => DefaultTabController(
    length: 2,
    child: PageFrame(
      title: '草稿箱',
      bottom: centerTabs(['本地', '站内']),
      child: const TabBarView(children: [DraftList(), _SiteDrafts()]),
    ),
  );
}

class _SiteDrafts extends ConsumerWidget {
  const _SiteDrafts();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(profileProvider).asData?.value;
    return AccountRequired(
      child: s?.isReal == true
          ? MyContentList(
              key: ValueKey('${s!.owner}:${s.sessionValid}:draft'),
              kind: MyContentKind.draft,
              owner: s.owner,
            )
          : const SizedBox.shrink(),
    );
  }
}

class DraftList extends ConsumerWidget {
  const DraftList({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(profileProvider).asData?.value;
    final owner = s?.owner ?? 'javbus:guest';
    return ref
        .watch(localDraftsProvider(owner))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: StatusView(
              message: '草稿读取失败',
              action: '重试',
              onAction: () => ref.invalidate(localDraftsProvider(owner)),
            ),
          ),
          data: (all) {
            final items = all;
            return ScrollToTop(
              child: RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(localDraftsProvider(owner));
                  await ref.read(localDraftsProvider(owner).future);
                },
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  key: const PageStorageKey('local-drafts'),
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 80),
                  children: [
                    if (items.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 40),
                        child: StatusView(message: '暂无草稿'),
                      ),
                    for (final entry in items.entries)
                      _draftTile(context, ref, entry, owner),
                  ],
                ),
              ),
            );
          },
        );
  }

  Widget _draftTile(
    BuildContext context,
    WidgetRef ref,
    MapEntry<String, String> entry,
    String owner,
  ) {
    ForumDraft draft;
    try {
      draft = ForumDraft.fromJson(
        Map<String, dynamic>.from(jsonDecode(entry.value) as Map),
      );
    } catch (_) {
      return ListTile(
        title: const Text('无法解析的草稿'),
        subtitle: const Text('原始数据已保留'),
      );
    }
    final boardId = draft.boardId;
    final postId = draft.postId;
    final parent = draft.parent;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 6),
      leading: const Icon(FLucideIcons.filePenLine),
      title: Text(
        draft.title.isEmpty ? (parent == null ? '回复草稿' : '点评草稿') : draft.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(draft.body, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: '删除草稿',
        icon: const Icon(FLucideIcons.trash2, size: 20),
        onPressed: () async {
          final pendingKey = 'forum-pending/${entry.key}';
          bool pending;
          try {
            pending =
                await ref.read(localStoreProvider).readRecord(pendingKey) !=
                null;
          } catch (_) {
            if (context.mounted) inform(context, '草稿状态暂不可用，请重试');
            return;
          }
          if (!context.mounted) return;
          if (!await confirm(
            context,
            '删除草稿？',
            pending ? '这份草稿有结果未确认的提交。删除时也会清除本机核对记录，站内内容不会撤回。' : '仅删除这份本地草稿。',
          )) {
            return;
          }
          try {
            await ref.read(forumDraftsProvider).saveDraft(entry.key, null);
            ref.invalidate(localDraftsProvider(owner));
          } catch (_) {
            if (context.mounted) inform(context, '草稿未删除，请重试');
          }
        },
      ),
      onTap: () async {
        if (boardId != null && owner.startsWith('javbus:user:')) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SitePostComposer(
                board: ForumBoard.values.firstWhere(
                  (b) => b.id == boardId,
                  orElse: () => ForumBoard.discussion,
                ),
                localKey: entry.key,
                draftId: draft.operation == 'topic' ? draft.pageUrl : null,
              ),
            ),
          );
        } else if (postId != null) {
          await showReplyEditor(
            context,
            postId: postId,
            parent: parent,
            replyTo: draft.replyTo,
            draftKey: entry.key,
          );
        } else {
          inform(context, '原目标暂不可用，草稿仍保留');
        }
        ref.invalidate(localDraftsProvider(owner));
      },
    );
  }
}
