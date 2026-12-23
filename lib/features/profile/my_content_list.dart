import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/pull_refresh.dart';
import '../../shared/widgets/scroll_to_top.dart';
import 'my_content_repository.dart';

class MyContentList extends ConsumerStatefulWidget {
  const MyContentList({
    super.key,
    required this.kind,
    required this.owner,
    this.repository,
    this.nested = false,
  });
  final MyContentKind kind;
  final String owner;
  final MyContentRepository? repository;
  final bool nested;
  @override
  ConsumerState<MyContentList> createState() => _MyContentListState();
}

class _MyContentListState extends ConsumerState<MyContentList>
    with AutomaticKeepAliveClientMixin {
  final scroll = ScrollController();
  final items = <MyContentEntry>[];
  final visited = <Uri>{};
  Uri? next;
  bool loading = true;
  Object? error;
  int generation = 0;
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    scroll.addListener(_scroll);
    load(refresh: true);
  }

  void _scroll() {
    if (scroll.hasClients &&
        scroll.position.extentAfter < 240 &&
        !loading &&
        error == null &&
        next != null) {
      load();
    }
  }

  Future<void> load({bool refresh = false}) async {
    if (!refresh && (loading || next == null)) return;
    final ticket = refresh ? ++generation : generation;
    final target = refresh ? null : next;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (target != null && visited.contains(target)) {
        throw const CatalogFailure('分页重复，请下拉刷新');
      }
      final page =
          await (widget.repository ?? ref.read(myContentRepositoryProvider)!)
              .fetch(widget.kind, next: target);
      if (!mounted || generation != ticket) return;
      if (!refresh &&
          page.items.every((e) => items.any((old) => old.key == e.key)) &&
          page.next != null) {
        throw const CatalogFailure('分页未推进，已有内容已保留');
      }
      setState(() {
        if (refresh) {
          items.clear();
          visited.clear();
        }
        if (target != null) visited.add(target);
        final seen = items.map((e) => e.key).toSet();
        items.addAll(page.items.where((e) => seen.add(e.key)));
        next = page.next;
      });
    } catch (e) {
      if (mounted && generation == ticket) setState(() => error = e);
    } finally {
      if (mounted && generation == ticket) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    generation++;
    scroll.dispose();
    super.dispose();
  }

  String get empty => switch (widget.kind) {
    MyContentKind.topic => '还没有主题',
    MyContentKind.reply => '还没有回复记录',
    MyContentKind.comment => '还没有点评记录',
    MyContentKind.draft => '还没有站内草稿',
  };
  @override
  Widget build(BuildContext context) {
    super.build(context);
    final list = LayoutBuilder(
      builder: (context, constraints) => _list(context, constraints.maxHeight),
    );
    return PostListSurface(child: list);
  }

  Widget _list(BuildContext context, double height) {
    final first = items.isEmpty;
    return ReadFailureBoundary(
      error: loading ? null : error,
      revision: generation,
      message: readFailureMessage(error, pagination: !first),
      child: ReadRetryScroll(
        failedPage: error != null && !first,
        loading: loading,
        onRetry: () => load(refresh: first),
        child: ScrollToTop(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (widget.nested &&
                  notification.depth == 0 &&
                  notification is ScrollUpdateNotification &&
                  notification.metrics.extentAfter < 240 &&
                  !loading &&
                  error == null &&
                  next != null) {
                load();
              }
              return false;
            },
            child: PullRefresh(
              onRefresh: () => load(refresh: error != null ? first : true),
              child: ListView.builder(
                key: PageStorageKey(
                  'my-content-${widget.owner}-${widget.kind.name}',
                ),
                controller: widget.nested ? null : scroll,
                primary: widget.nested ? true : null,
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: items.length + 1,
                itemBuilder: (context, index) {
                  if (index == items.length) {
                    if (loading) {
                      return const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: ListProgress()),
                      );
                    }
                    if (error != null) {
                      return const SizedBox.shrink();
                    }
                    if (first) {
                      if (height < 240) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 16,
                          ),
                          child: Text(
                            empty,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: context.theme.colors.mutedForeground,
                              height: 1.7,
                            ),
                          ),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.only(
                          top: 60,
                          left: 24,
                          right: 24,
                        ),
                        child: StatusView(message: empty),
                      );
                    }
                    if (next != null) {
                      return TextButton(
                        onPressed: () => load(),
                        child: const Text('加载更多'),
                      );
                    }
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Text('已显示全部', style: TextStyle(fontSize: 12)),
                      ),
                    );
                  }
                  final e = items[index];
                  final activity =
                      widget.kind == MyContentKind.reply ||
                      widget.kind == MyContentKind.comment;
                  void open() {
                    if (widget.kind == MyContentKind.draft ||
                        e.editUri != null) {
                      context
                          .push('/forum/draft/${e.item.id.split(':').last}')
                          .then((_) {
                            if (mounted) load(refresh: true);
                          });
                      return;
                    }
                    context.push(
                      Uri(
                        path: '/post/${e.item.id}',
                        queryParameters: {if (e.pid != null) 'reply': e.pid!},
                      ).toString(),
                    );
                  }

                  return _ActivityRow(
                    entry: e,
                    activity: activity,
                    onTap: open,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.entry,
    required this.activity,
    required this.onTap,
  });
  final MyContentEntry entry;
  final bool activity;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final body = entry.body.trim();
    final quote = activity && body.isNotEmpty && body != entry.item.title;
    final meta = [
      if (entry.item.board != null) entry.item.board!.label,
      if (activity && entry.pid == null) '原楼层暂不可定位',
    ].join(' · ');
    final small = TextStyle(color: colors.mutedForeground, fontSize: 12);
    return Material(
      color: colors.card,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colors.border, width: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                quote ? body : entry.item.title,
                maxLines: activity ? 3 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.5,
                  fontWeight: activity ? FontWeight.w400 : FontWeight.w600,
                ),
              ),
              if (quote) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.muted,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('原帖', style: small.copyWith(height: 1.75)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          entry.item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (meta.isNotEmpty || entry.time != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: Text(meta, style: small)),
                    if (entry.time != null)
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            entry.time!,
                            style: small,
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
