import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../forum/forum_images.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'site_account.dart';
import 'site_account_pages.dart';
import 'site_messages.dart';
import 'site_notice_list.dart';
import 'site_notices.dart';

class SiteMessagesPage extends ConsumerWidget {
  const SiteMessagesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(profileProvider).asData?.value.owner ?? 'guest';
    final feed = ref.watch(siteNoticeFeedProvider(owner));
    return DefaultTabController(
      length: 2,
      child: PageFrame(
        title: '消息',
        actions: [
          ListenableBuilder(
            listenable: feed,
            builder: (context, _) => Builder(
              builder: (anchor) => IconButton(
                tooltip: '消息菜单',
                icon: const Icon(FLucideIcons.ellipsis),
                onPressed: feed.busy
                    ? null
                    : () async {
                        final action = await chooseAppMenu<String>(
                          context,
                          label: '消息菜单',
                          anchor: anchor,
                          items: const [
                            AppMenuItem(
                              value: 'read',
                              label: '全部标为已读',
                              icon: FLucideIcons.checkCheck,
                            ),
                          ],
                        );
                        if (action == null || !context.mounted) return;
                        final accepted = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: const Text('全部标为已读？'),
                            content: const Text('将网站上的所有提醒标为已读，私信不受影响。'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(c, false),
                                child: const Text('取消'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(c, true),
                                child: const Text('标为已读'),
                              ),
                            ],
                          ),
                        );
                        if (accepted != true ||
                            !context.mounted ||
                            ref.read(profileProvider).asData?.value.owner !=
                                owner) {
                          return;
                        }
                        try {
                          await feed.markAll();
                          if (context.mounted) {
                            inform(
                              context,
                              '网站提醒已全部标为已读',
                              kind: AppFeedbackKind.success,
                            );
                          }
                        } catch (e) {
                          if (context.mounted) {
                            inform(
                              context,
                              e is CatalogFailure ? e.message : '未能标记已读，请稍后核对',
                            );
                          }
                        }
                      },
              ),
            ),
          ),
        ],
        bottom: centerTabs(['提醒', '私信']),
        child: AccountRequired(
          child: TabBarView(
            children: [
              SiteNoticeList(key: ValueKey('$owner:notices'), feed: feed),
              SitePmList(key: ValueKey('$owner:pm')),
            ],
          ),
        ),
      ),
    );
  }
}

class SitePmList extends ConsumerStatefulWidget {
  const SitePmList({super.key});
  @override
  ConsumerState<SitePmList> createState() => _SitePmListState();
}

class _SitePmListState extends ConsumerState<SitePmList>
    with AutomaticKeepAliveClientMixin {
  SitePmPage? data;
  Object? error;
  bool busy = false;
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    load();
  }

  bool retryMore = false;
  int refreshId = 0;

  Future<void> _refreshUnread(
    Future<bool?> result,
    String owner,
    int id,
  ) async {
    final unread = await result;
    if (!mounted ||
        id != refreshId ||
        unread == null ||
        ref.read(profileProvider).asData?.value.owner != owner) {
      return;
    }
    ref
        .read(siteUnreadProvider.notifier)
        .update(owner, unread || (data?.items.any((m) => m.unread) ?? false));
  }

  Future<void> load({bool more = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final owner = ref.read(profileProvider).asData?.value.owner;
    try {
      final repo = ref.read(siteMessagesProvider)!;
      final id = more ? refreshId : ++refreshId;
      // Attach the error handler immediately, even if the list itself fails.
      final badge = more || owner == null
          ? null
          : Future<bool?>.sync(repo.unread).onError<Object>((_, _) => null);
      final result = await repo.list(next: more ? data?.next : null);
      if (!mounted || ref.read(profileProvider).asData?.value.owner != owner) {
        return;
      }
      setState(
        () => data = SitePmPage([
          if (more) ...data!.items,
          ...result.items,
        ], next: result.next),
      );
      if (owner != null && badge != null) {
        if (result.items.any((m) => m.unread)) {
          ref.read(siteUnreadProvider.notifier).update(owner, true);
        }
        unawaited(_refreshUnread(badge, owner, id));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e;
          retryMore = more;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ScrollToTop(
      child: PullRefresh(
        onRefresh: () => load(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 80),
          children: [
            for (final m in data?.items ?? <SitePm>[])
              ListTile(
                leading: ForumAvatar(
                  name: m.name.isEmpty ? '用户' : m.name,
                  url: m.avatar,
                  referer:
                      'https://www.javbus.com/forum/home.php?mod=space&do=pm',
                ),
                title: Text(m.name.isEmpty ? '用户 ${m.uid}' : m.name),
                subtitle: Text(
                  '${m.body}\n${m.time}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: m.unread
                    ? const Icon(Icons.circle, size: 8)
                    : const Icon(Icons.chevron_right),
                onTap: () =>
                    context.push('/me/chat/javbus:user:${m.uid}').then((_) {
                      if (mounted) load();
                    }),
              ),
            if (busy) const Center(child: ListProgress()),
            if (error != null)
              StatusView(
                message: error is CatalogFailure
                    ? (error as CatalogFailure).message
                    : '私信读取失败',
                action: '重试',
                onAction: () => load(more: retryMore),
              ),
            if (data?.items.isEmpty == true && !busy)
              const StatusView(message: '暂无私信会话'),
            if (data?.next != null && !busy)
              TextButton(
                onPressed: () => load(more: true),
                child: const Text('加载更多'),
              ),
          ],
        ),
      ),
    );
  }
}

class SiteChatPage extends ConsumerStatefulWidget {
  const SiteChatPage({super.key, required this.uid});
  final String uid;
  @override
  ConsumerState<SiteChatPage> createState() => _SiteChatPageState();
}

class _SiteChatPageState extends ConsumerState<SiteChatPage> {
  final input = TextEditingController();
  SitePmPage? data;
  Object? error;
  bool busy = false, uncertain = false;
  SitePmForm? form;
  @override
  void initState() {
    super.initState();
    restorePending();
    load();
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> restorePending() async {
    final pending = await ref.read(siteMessagesProvider)!.pending();
    if (!mounted || pending == null) return;
    setState(() {
      uncertain = true;
      error = const SiteMutationFailure('上次发送结果待核对，请先刷新对话', uncertain: true);
      if (pending['uid'] == widget.uid) {
        input.text = pending['body'] as String? ?? '';
      }
    });
  }

  Future<void> load({bool more = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await ref
          .read(siteMessagesProvider)!
          .chat(widget.uid, next: more ? data?.next : null);
      if (mounted) {
        setState(
          () => data = SitePmPage([
            if (more) ...data!.items,
            ...result.items,
          ], next: result.next),
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> send() async {
    if (busy || input.text.trim().isEmpty || uncertain) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final repo = ref.read(siteMessagesProvider)!;
      form = await repo.prepare(widget.uid);
      final verified = await repo.send(form!, input.text);
      if (!mounted ||
          form!.owner != ref.read(profileProvider).asData?.value.owner) {
        return;
      }
      data = verified;
      input.clear();
      if (mounted) inform(context, '私信已发送', kind: AppFeedbackKind.success);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e;
          uncertain = e is SiteMutationFailure && e.uncertain;
        });
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title:
        ref.watch(siteProfileProvider(widget.uid)).asData?.value.name ??
        '用户 ${widget.uid}',
    actions: [
      IconButton(
        tooltip: '查看空间',
        onPressed: () => context.push('/space/javbus:user:${widget.uid}'),
        icon: const Icon(Icons.person_outline),
      ),
    ],
    child: AccountRequired(
      child: Column(
        children: [
          Expanded(
            child: PullRefresh(
              onRefresh: () => load(),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  if (data?.next != null)
                    TextButton(
                      onPressed: busy ? null : () => load(more: true),
                      child: const Text('查看更多记录'),
                    ),
                  for (final m in data?.items ?? <SitePm>[])
                    Align(
                      alignment: m.mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText(
                                  m.body,
                                  style: const TextStyle(height: 1.7),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  m.time,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (data?.items.isEmpty == true && !busy)
                    const StatusView(message: '暂无对话记录'),
                  if (busy) const Center(child: ListProgress()),
                ],
              ),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                error is CatalogFailure
                    ? (error as CatalogFailure).message
                    : '读取失败，请刷新重试',
              ),
            ),
          if (uncertain)
            TextButton(
              onPressed: () =>
                  showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('已核对未发送？'),
                      content: const Text('请先刷新并核对网站。仅确认没有发布后，才重新编辑发送。'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('继续核对'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('确认未发送'),
                        ),
                      ],
                    ),
                  ).then((v) async {
                    if (v == true) {
                      await ref.read(siteMessagesProvider)!.acknowledgeUnsent();
                    }
                    if (v == true && mounted) setState(() => uncertain = false);
                  }),
              child: const Text('核对发送结果'),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 2000,
                    readOnly: busy,
                    decoration: const InputDecoration(
                      hintText: '输入私信',
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '发送私信',
                  onPressed: busy || uncertain ? null : send,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
