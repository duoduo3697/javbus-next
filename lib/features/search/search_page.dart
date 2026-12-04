import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';
import '../forum/forum_read_repository.dart';
import '../profile/profile_repository.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, required this.initialScope});
  final SearchScope initialScope;
  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final input = TextEditingController();
  late SearchScope scope = widget.initialScope;
  String? keyword;
  int submission = 0;
  Future<void> submit(String value) async {
    final term = value.trim();
    if (term.isEmpty) return;
    input.text = term;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      keyword = term;
      submission++;
    });
    try {
      await ref.read(historyProvider.notifier).remember(scope, term);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('搜索历史未保存')));
      }
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(historyProvider)[scope]!;
    final realForum = ref.watch(forumReadRepositoryProvider) != null;
    final owner = ref.watch(profileProvider).asData?.value.owner;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: FTextField(
          control: .managed(controller: input),
          autofocus: false,
          textInputAction: TextInputAction.search,
          hint: scope == SearchScope.library ? '搜索影片名称或识别码' : '搜索讨论、互助和网站建议',
          onSubmit: submit,
        ),
        actions: [
          IconButton(
            tooltip: '提交搜索',
            onPressed: () => submit(input.text),
            icon: const Icon(FLucideIcons.search, semanticLabel: '提交搜索'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                for (final (value, title) in [
                  (SearchScope.library, '片源库'),
                  (SearchScope.forum, '论坛'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FButton(
                      variant: scope == value ? .primary : .outline,
                      onPress: () {
                        setState(() => scope = value);
                        if (keyword != null) submit(keyword!);
                      },
                      child: Text(title),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: keyword == null
                ? ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '最近搜索',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (history.isNotEmpty)
                            IconButton(
                              tooltip: '清空当前搜索历史',
                              icon: const Icon(
                                FLucideIcons.trash2,
                                size: 20,
                                semanticLabel: '清空当前搜索历史',
                              ),
                              onPressed: () async {
                                try {
                                  await ref
                                      .read(historyProvider.notifier)
                                      .clear(scope);
                                } catch (_) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('历史清空失败，请重试'),
                                      ),
                                    );
                                  }
                                }
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (history.isEmpty) const StatusView(message: '还没有搜索记录'),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final term in history)
                            ActionChip(
                              label: Text(term),
                              onPressed: () => submit(term),
                            ),
                        ],
                      ),
                    ],
                  )
                : ContentFeed(
                    key: ValueKey(
                      scope == SearchScope.forum && realForum
                          ? 'forum-search:$owner'
                          : '${scope.name}:$keyword:$submission',
                    ),
                    submission: submission,
                    query: FeedQuery(
                      scope == SearchScope.library
                          ? ContentKind.movie
                          : ContentKind.post,
                      keyword: keyword!,
                      order: ForumOrder.updated,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
