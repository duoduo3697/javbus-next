import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/filter_panel.dart';
import '../../shared/widgets/filter_summary.dart';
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
    onPressed: () => _editMode(context),
    icon: const Icon(FLucideIcons.slidersHorizontal),
  );
}

Future<void> _editMode(BuildContext context) => showFilterPanel<void>(
  context,
  simple: true,
  builder: (_) => const _ActorBrowseSheet(),
);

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
    return FilterPanel(
      title: '浏览方式',
      busy: saving,
      groups: [
        FilterGroup(
          child: FilterChoices<ActorBrowseMode>(
            value: draft,
            options: [
              for (final mode in ActorBrowseMode.values) (mode, mode.label),
            ],
            onChanged: saving || !valid
                ? null
                : (mode) => setState(() => draft = mode),
          ),
        ),
      ],
      onReset: valid
          ? () => setState(() => draft = ActorBrowseMode.recommendations)
          : null,
      onApply: !valid
          ? null
          : () async {
              setState(() => saving = true);
              try {
                await ref.read(actorBrowseModeProvider.notifier).select(draft);
                if (context.mounted && valid) Navigator.pop(context);
              } catch (_) {
                if (context.mounted) showAppFeedback(context, '浏览方式未保存，请重试');
              } finally {
                if (mounted) setState(() => saving = false);
              }
            },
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
  const _ActorDirectory({this.filtered = false});
  final bool filtered;
  @override
  Widget build(BuildContext context) => ContentFeed(
    key: const PageStorageKey('actresses'),
    query: const FeedQuery(ContentKind.actress),
    headerSlivers: [
      if (filtered)
        const SliverToBoxAdapter(
          child: _ActorSummary(ActorBrowseMode.directory),
        ),
    ],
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
                ? const _ActorDirectory(filtered: true)
                : ActorBrowsePanel(mode: value),
          ),
      ],
    );
  }
}

class _ActorSummary extends ConsumerWidget {
  const _ActorSummary(this.mode, {this.total});
  final ActorBrowseMode mode;
  final int? total;
  @override
  Widget build(BuildContext context, WidgetRef ref) => FilterSummary(
    conditions: [
      (
        label: total == null ? mode.label : '${mode.label} · $total 位',
        onPressed: () => _editMode(context),
      ),
    ],
    onReset: () async {
      try {
        await ref
            .read(actorBrowseModeProvider.notifier)
            .select(ActorBrowseMode.recommendations);
      } catch (_) {
        if (context.mounted) showAppFeedback(context, '浏览方式未保存，请重试');
      }
    },
  );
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
                  SliverToBoxAdapter(
                    child: _ActorSummary(
                      widget.mode,
                      total: data?.monthly.length,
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
