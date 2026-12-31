import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/platform_actions.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../forum/forum_images.dart';
import 'profile_widgets.dart';
import 'site_notices.dart';

class SiteNoticeList extends ConsumerStatefulWidget {
  const SiteNoticeList({super.key, required this.feed});
  final SiteNoticeFeed feed;
  @override
  ConsumerState<SiteNoticeList> createState() => _SiteNoticeListState();
}

class _SiteNoticeListState extends ConsumerState<SiteNoticeList>
    with AutomaticKeepAliveClientMixin {
  bool unreadOnly = false;
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.feed.load();
    });
  }

  Future<void> open(NoticeLink link) async {
    if (link.route != null) {
      await context.push(link.route!);
    } else if (link.url != null) {
      try {
        await ref.read(platformActionsProvider).openExternal(link.url!);
      } catch (_) {
        if (mounted) inform(context, '无法打开链接，请稍后重试');
      }
    }
  }

  Future<void> detail(SiteNotice n) async {
    final target = n.links
        .where((l) => l.route?.startsWith('/post/') == true)
        .firstOrNull;
    if (target != null) {
      await open(target);
      return;
    }
    final chosen = await showDialog<NoticeLink>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${n.scope.label}提醒'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(n.body, style: const TextStyle(height: 1.6)),
              if (n.time.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(n.time),
                ),
              for (final link in n.links)
                TextButton(
                  onPressed: () => Navigator.pop(c, link),
                  child: Text(link.label),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (mounted && chosen != null) await open(chosen);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: widget.feed,
      builder: (context, _) {
        final feed = widget.feed;
        final rows = unreadOnly
            ? feed.items.where((n) => n.wasUnread).toList()
            : feed.items;
        final atEnd =
            !feed.busy &&
            !feed.hasMore &&
            feed.loaded &&
            feed.error == null &&
            rows.isNotEmpty;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Row(
                children: [
                  ContentTag(
                    label: '全部',
                    selected: !unreadOnly,
                    onPressed: () => setState(() => unreadOnly = false),
                  ),
                  const SizedBox(width: 8),
                  ContentTag(
                    label: '未读',
                    selected: unreadOnly,
                    onPressed: () => setState(() => unreadOnly = true),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '查看提醒会将该分类标为已读',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            Expanded(
              child: ScrollToTop(
                child: EndOfListHint(
                  message: atEnd ? '已显示全部提醒' : null,
                  child: PullRefresh(
                    onRefresh: () => feed.load(refresh: true),
                    child: ListView.builder(
                      key: const PageStorageKey('site-notices'),
                      padding: const EdgeInsets.only(bottom: 80),
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: rows.length + (atEnd ? 0 : 1),
                      itemBuilder: (context, index) {
                        if (index == rows.length) {
                          return Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                if (feed.busy)
                                  const Padding(
                                    padding: EdgeInsets.all(24),
                                    child: ListProgress(),
                                  ),
                                if (feed.error != null)
                                  StatusView(
                                    message: feed.error!,
                                    action: '重试',
                                    onAction: feed.busy ? null : feed.retry,
                                  ),
                                if (!feed.busy &&
                                    rows.isEmpty &&
                                    feed.loaded &&
                                    feed.error == null)
                                  StatusView(
                                    message: unreadOnly
                                        ? (feed.hasMore
                                              ? '暂无未读提醒'
                                              : '本次读取时没有未读提醒')
                                        : '暂无提醒',
                                  ),
                                if (!feed.busy && feed.hasMore)
                                  TextButton(
                                    onPressed: () => feed.load(),
                                    child: const Text('加载更多'),
                                  ),
                              ],
                            ),
                          );
                        }
                        final n = rows[index];
                        return ListTile(
                          key: ValueKey('notice:${n.id}'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          leading: n.uid == null
                              ? const SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Icon(Icons.notifications_none),
                                )
                              : ForumAvatar(
                                  name: n.name,
                                  url: n.avatar,
                                  referer: n.scope.uri.toString(),
                                  onTap: () => context.push(
                                    '/space/javbus:user:${n.uid}',
                                  ),
                                ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  n.uid == null
                                      ? (n.scope.label.endsWith('提醒')
                                            ? n.scope.label
                                            : '${n.scope.label}提醒')
                                      : '${n.scope.label} · ${n.name}',
                                  style: TextStyle(
                                    fontWeight: n.wasUnread
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                ),
                              ),
                              if (n.wasUnread)
                                const Padding(
                                  padding: EdgeInsets.only(left: 8),
                                  child: Text(
                                    '本次新提醒',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  n.body,
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(height: 1.6),
                                ),
                                if (n.time.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      n.time,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          onTap: () => detail(n),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
