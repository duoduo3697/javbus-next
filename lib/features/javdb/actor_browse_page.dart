import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/movie_cards.dart';
import '../../shared/widgets/scroll_to_top.dart';
import 'actor_browse.dart';
import 'supplement_catalog.dart';
import 'supplement_state.dart';

final actorBrowseModeProvider =
    NotifierProvider<ActorBrowseModes, ActorBrowseMode>(ActorBrowseModes.new);

class ActorBrowseModes extends Notifier<ActorBrowseMode> {
  @override
  ActorBrowseMode build() =>
      ActorBrowseMode.values
          .where(
            (mode) =>
                mode.name ==
                ref.read(preferencesProvider).getString('actors.browseMode'),
          )
          .firstOrNull ??
      ActorBrowseMode.recommendations;

  Future<void> select(ActorBrowseMode mode) async {
    final session = ref.read(supplementSessionProvider);
    final ticket = session?.revision;
    if (session?.available != true) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    if (!await ref
        .read(preferencesProvider)
        .setString('actors.browseMode', mode.name)) {
      throw const CatalogFailure('浏览方式未保存，请重试');
    }
    if (ref.mounted && session!.available && session.revision == ticket) {
      state = mode;
    }
  }
}

class ActorBrowseFilterButton extends StatelessWidget {
  const ActorBrowseFilterButton({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '切换演员浏览方式',
    onPressed: () => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.theme.colors.background,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => const _ActorBrowseSheet(),
    ),
    icon: const Icon(FLucideIcons.slidersHorizontal),
  );
}

class _ActorBrowseSheet extends ConsumerStatefulWidget {
  const _ActorBrowseSheet();
  @override
  ConsumerState<_ActorBrowseSheet> createState() => _ActorBrowseSheetState();
}

class _ActorBrowseSheetState extends ConsumerState<_ActorBrowseSheet> {
  late final session = ref.read(supplementSessionProvider);
  late final ticket = session?.revision;
  late ActorBrowseMode draft = ref.read(actorBrowseModeProvider);
  bool saving = false;
  bool get valid => session?.available == true && session?.revision == ticket;

  @override
  Widget build(BuildContext context) {
    ref.watch(supplementStatusProvider);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '浏览方式',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭演员筛选',
                    onPressed: saving ? null : () => Navigator.pop(context),
                    icon: const Icon(FLucideIcons.x),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in ActorBrowseMode.values)
                        ContentTag(
                          label: mode.label,
                          selected: draft == mode,
                          onPressed: saving || !valid
                              ? null
                              : () => setState(() => draft = mode),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  FButton(
                    variant: .outline,
                    onPress: saving || !valid
                        ? null
                        : () => setState(
                            () => draft = ActorBrowseMode.recommendations,
                          ),
                    child: const Text('重置'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FButton(
                      onPress: saving || !valid
                          ? null
                          : () async {
                              setState(() => saving = true);
                              try {
                                await ref
                                    .read(actorBrowseModeProvider.notifier)
                                    .select(draft);
                                if (context.mounted && valid) {
                                  Navigator.pop(context);
                                }
                              } catch (_) {
                                if (context.mounted) {
                                  showAppFeedback(context, '浏览方式未保存，请重试');
                                }
                              } finally {
                                if (mounted) setState(() => saving = false);
                              }
                            },
                      child: Text(saving ? '正在保存…' : '应用'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ActorBrowsePage extends ConsumerWidget {
  const ActorBrowsePage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(supplementAvailableProvider)) {
      return const _ActorDirectory();
    }
    ref.watch(supplementStatusProvider);
    final session = ref.read(supplementSessionProvider)!;
    return _ActorBrowseBody(key: ValueKey((session.owner, session.revision)));
  }
}

class _ActorDirectory extends StatelessWidget {
  const _ActorDirectory();
  @override
  Widget build(BuildContext context) => const ContentFeed(
    key: PageStorageKey('actresses'),
    query: FeedQuery(ContentKind.actress),
    emptyMessage: '暂时没有演员资料',
  );
}

class _ActorBrowseBody extends ConsumerStatefulWidget {
  const _ActorBrowseBody({super.key});
  @override
  ConsumerState<_ActorBrowseBody> createState() => _ActorBrowseBodyState();
}

class _ActorBrowseBodyState extends ConsumerState<_ActorBrowseBody>
    with AutomaticKeepAliveClientMixin {
  final visited = <ActorBrowseMode>{};
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    final mode = ref.watch(actorBrowseModeProvider);
    visited.add(mode);
    return IndexedStack(
      index: mode.index,
      children: [
        for (final value in ActorBrowseMode.values)
          TickerMode(
            enabled: mode == value,
            child: !visited.contains(value)
                ? const SizedBox.shrink()
                : value == ActorBrowseMode.directory
                ? const _ActorDirectory()
                : ActorBrowsePanel(mode: value),
          ),
      ],
    );
  }
}

class ActorBrowsePanel extends ConsumerStatefulWidget {
  const ActorBrowsePanel({super.key, required this.mode});
  final ActorBrowseMode mode;
  @override
  ConsumerState<ActorBrowsePanel> createState() => _ActorBrowsePanelState();
}

class _ActorBrowsePanelState extends ConsumerState<ActorBrowsePanel> {
  late final ActorBrowseController controller;
  final expanded = <ActorGroup>{};
  @override
  void initState() {
    super.initState();
    final repository = ref.read(catalogProvider);
    controller = ActorBrowseController(
      cached: () async => repository is SupplementCatalog
          ? repository.cachedActorBrowse(widget.mode)
          : null,
      fetch: () async {
        if (repository is! SupplementCatalog) {
          throw const CatalogFailure('演员资料暂不可用');
        }
        return repository.fetchActorBrowse(widget.mode);
      },
    )..restore();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Widget header(String title, {Widget? trailing}) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  Widget count(int value) => Text(
    '$value 位',
    style: TextStyle(fontSize: 12, color: context.theme.colors.mutedForeground),
  );

  Widget group(ActorGroup group, List<CatalogItem> items) =>
      SliverLayoutBuilder(
        builder: (context, constraints) {
          final columns = ActorGridMetrics(
            context,
            constraints.crossAxisExtent,
            items,
            showSource: true,
          ).columns;
          final canExpand = items.length > columns;
          final isExpanded = expanded.contains(group);
          return SliverMainAxisGroup(
            slivers: [
              header(
                group.label,
                trailing: canExpand
                    ? TextButton(
                        key: ValueKey('actors-expand-${group.name}'),
                        onPressed: () => setState(() {
                          if (isExpanded) {
                            expanded.remove(group);
                          } else {
                            expanded.add(group);
                          }
                        }),
                        style: TextButton.styleFrom(
                          foregroundColor: context.theme.colors.mutedForeground,
                          minimumSize: const Size(48, 48),
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(isExpanded ? '收起' : '展开 ${items.length} 位'),
                            const SizedBox(width: 4),
                            Icon(
                              isExpanded
                                  ? FLucideIcons.chevronUp
                                  : FLucideIcons.chevronDown,
                              size: 16,
                            ),
                          ],
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: count(items.length),
                      ),
              ),
              if (items.isNotEmpty)
                ItemGrid(
                  key: ValueKey('actors-group-${group.name}'),
                  items: canExpand && !isExpanded
                      ? items.take(columns).toList()
                      : items,
                ),
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final data = controller.data;
      final monthly = widget.mode == ActorBrowseMode.monthly;
      return ReadFailureBoundary(
        error: controller.error,
        revision: controller.revision,
        child: ScrollToTop(
          child: RefreshIndicator(
            onRefresh: controller.refresh,
            child: CustomScrollView(
              key: PageStorageKey('actors-${widget.mode.name}'),
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (monthly)
                  header(
                    '演员月榜',
                    trailing: data == null ? null : count(data.monthly.length),
                  )
                else
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text('推荐', style: TextStyle(fontSize: 14)),
                    ),
                  ),
                if (data != null)
                  if (monthly)
                    ItemGrid(items: data.monthly, showRank: true)
                  else
                    for (final value in ActorGroup.values)
                      group(value, data.groups[value] ?? const []),
                if (controller.loading && data == null)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (controller.error == null &&
                    data != null &&
                    data.groups.values.every((items) => items.isEmpty))
                  SliverToBoxAdapter(
                    child: StatusView(
                      message: monthly ? '当前月榜暂无演员' : '暂时没有推荐演员',
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
        ),
      );
    },
  );
}
