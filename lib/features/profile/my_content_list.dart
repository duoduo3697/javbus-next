import '../../shared/widgets/app_feedback.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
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
    return widget.kind == MyContentKind.topic
        ? PostListSurface(child: list)
        : ScrollToTop(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: list,
              ),
            ),
          );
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
            child: RefreshIndicator(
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
                        child: Center(child: CircularProgressIndicator()),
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

                  if (widget.kind == MyContentKind.topic && e.editUri == null) {
                    return PostTile(
                      item: e.item,
                      metadata: e.time ?? '',
                      onTap: open,
                    );
                  }
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 14,
                    ),
                    title: Text(
                      activity && e.body.isNotEmpty ? e.body : e.item.title,
                      maxLines: activity ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(height: 1.6),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (activity)
                            Text(
                              '原帖 · ${e.item.title}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (e.item.board != null) Text(e.item.board!.label),
                          if (activity && e.pid == null) const Text('原楼层暂不可定位'),
                          if (e.editUri != null) const Text('站内草稿'),
                          if (e.time != null)
                            Text(e.time!, style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right, size: 20),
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
