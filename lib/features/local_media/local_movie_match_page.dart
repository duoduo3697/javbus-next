part of 'local_media_page.dart';

class LocalMovieMatchPage extends ConsumerStatefulWidget {
  const LocalMovieMatchPage({
    super.key,
    required this.owner,
    this.keyword = '',
  });
  final String owner, keyword;
  @override
  ConsumerState<LocalMovieMatchPage> createState() =>
      _LocalMovieMatchPageState();
}

class _LocalMovieMatchPageState extends ConsumerState<LocalMovieMatchPage> {
  late final input = TextEditingController(text: widget.keyword);
  MovieSearchController? searcher;
  late final session = ref.read(supplementSessionProvider);
  late final revision = session?.revision;
  late final supplemental = ref.read(supplementAvailableProvider);
  bool get valid =>
      ref.read(localMediaOwnerProvider) == widget.owner &&
      session?.revision == revision &&
      ref.read(supplementAvailableProvider) == supplemental;
  @override
  void initState() {
    super.initState();
    // Capture the session before the first request, including logged-out state.
    final _ = valid;
  }

  Future<void> search() async {
    if (!valid || searcher?.loading == true) return;
    final keyword = input.text.trim();
    if (keyword.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    searcher?.removeListener(changed);
    searcher?.dispose();
    final controller = MovieSearchController(
      ref.read(catalogProvider),
      keyword,
      MovieSearchType.all,
      MovieRange.all,
      includeBus: widget.owner.startsWith('javbus:'),
      includeSupplement: supplemental,
    )..addListener(changed);
    setState(() => searcher = controller);
    await controller.start();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    searcher?.removeListener(changed);
    searcher?.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(localMediaOwnerProvider);
    ref.watch(supplementAvailableProvider);
    ref.watch(supplementStatusProvider);
    final controller = searcher;
    final busy = controller?.loading == true;
    final matches = controller?.matches ?? <MovieSearchMatch>[];
    final atEnd =
        controller != null &&
        !busy &&
        !controller.hasMore &&
        !controller.hasErrors &&
        matches.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('匹配影片')),
      body: !valid
          ? const Center(child: Text('会话已变化，请返回后重新登录'))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: EndOfListHint(
                  message: atEnd ? '已显示全部结果' : null,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              FTextField(
                                control: .managed(controller: input),
                                label: const Text('番号或影片名称'),
                                onSubmit: (_) => search(),
                                enabled: !busy,
                              ),
                              const SizedBox(height: 12),
                              FButton(
                                onPress: busy ? null : search,
                                child: const Text('搜索影片'),
                              ),
                              if (busy)
                                const Padding(
                                  padding: EdgeInsets.only(top: 12),
                                  child: LinearProgressIndicator(),
                                ),
                              if (controller?.hasErrors == true)
                                StatusView(
                                  message: '部分查询未完成，已有结果保留。',
                                  action: '重试',
                                  onAction: busy ? null : controller!.retry,
                                ),
                            ],
                          ),
                        ),
                      ),
                      SliverList.builder(
                        itemCount: matches.length,
                        itemBuilder: (context, index) {
                          final item = matches[index].preferred;
                          return ListTile(
                            title: Text(item.displayTitle),
                            subtitle: Text(
                              catalogMovieCode(item) ?? item.subtitle,
                            ),
                            trailing: const Icon(FLucideIcons.link),
                            onTap: busy
                                ? null
                                : () {
                                    if (valid) Navigator.pop(context, item);
                                  },
                          );
                        },
                      ),
                      if (!atEnd)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: controller?.hasMore == true
                                ? FButton(
                                    variant: .outline,
                                    onPress: busy ? null : controller!.loadMore,
                                    child: const Text('加载更多'),
                                  )
                                : Text(
                                    controller == null
                                        ? '输入关键词搜索，再选择要关联的影片。'
                                        : busy
                                        ? '正在查询…'
                                        : controller.hasErrors
                                        ? '查询未完成，已有结果保留。'
                                        : '没有找到影片，请调整关键词。',
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
