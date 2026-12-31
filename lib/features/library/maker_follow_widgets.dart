import '../../shared/widgets/app_feedback.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/content_tag.dart';
import '../../shared/widgets/filter_panel.dart';
import '../auth/auth_repository.dart';
import '../profile/profile_repository.dart';
import 'maker_follows.dart';
import 'bus_genres.dart';
import 'library_filter_sheet.dart';

void _error(BuildContext context, Object error) {
  if (context.mounted) {
    showAppFeedback(
      context,
      error is CatalogFailure ? error.message : '操作未完成，请重试',
    );
  }
}

class MakerFollowButton extends ConsumerStatefulWidget {
  const MakerFollowButton({super.key, required this.maker, required this.item});
  final CatalogVendor maker;
  final CatalogItem item;
  @override
  ConsumerState<MakerFollowButton> createState() => _MakerFollowButtonState();
}

class _MakerFollowButtonState extends ConsumerState<MakerFollowButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider).asData?.value;
    if (profile?.sessionValid != true) return const SizedBox.shrink();
    final cache = ref
        .watch(makerFollowsProvider)
        .asData
        ?.value
        .entries[widget.maker.id];
    final auth = ref.watch(authRepositoryProvider);
    final info = widget.item.movieInfo;
    final label = widget.maker.id.startsWith('javbus:label:')
        ? '发行商'
        : widget.maker.id.startsWith('javbus:series:')
        ? '系列'
        : '制作商';
    final current =
        info?.favoriteOwner == profile?.owner &&
        info?.favoriteRevision == auth?.client.favoriteRevision;
    final selected = current
        ? info?.siteFavorites[widget.maker.id]
        : cache?.followed ??
              (info?.favoriteOwner == profile?.owner
                  ? info?.siteFavorites[widget.maker.id]
                  : null);
    return IconButton(
      tooltip: selected == true ? '取消收藏$label' : '收藏$label',
      onPressed: busy || selected == null
          ? null
          : () async {
              setState(() => busy = true);
              try {
                await ref
                    .read(makerFollowsProvider.notifier)
                    .setFollow(widget.maker, widget.item.pageUrl!, !selected);
              } catch (error) {
                if (context.mounted) _error(context, error);
              } finally {
                if (mounted) setState(() => busy = false);
              }
            },
      icon: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              selected == true ? Icons.favorite : FLucideIcons.heart,
              size: 18,
              color: selected == true ? context.theme.colors.primary : null,
            ),
    );
  }
}

class MakerLibraryFeed extends ConsumerWidget {
  const MakerLibraryFeed({super.key, this.onlyRegular = false});
  final bool onlyRegular;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileState = ref.watch(profileProvider);
    if (profileState.isLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    final profile = profileState.asData?.value;
    ref.watch(makerLoginSyncProvider);
    final follows = ref.watch(makerFollowsProvider);
    if (profile?.sessionValid == true && follows.isLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    final state = follows.asData?.value;
    final selected = profile?.sessionValid == true ? state?.selected : null;
    Future<void> sync() async {
      if (profile?.sessionValid != true) return;
      try {
        await ref.read(makerFollowsProvider.notifier).refreshAll();
      } catch (error) {
        if (context.mounted) _error(context, error);
      }
    }

    final scope = selected ?? ref.watch(busGenresProvider).filter;
    return ContentFeed(
      key: PageStorageKey(('maker-library', profile?.owner, scope)),
      query: FeedQuery(ContentKind.movie, filter: scope),
      groupMoviesByDate: selected?.startsWith('javbus:series:') != true,
      onRefresh: sync,
      onFirstPage: selected == null || !selected.startsWith('javbus:studio:')
          ? null
          : (items) {
              ref
                  .read(makerFollowsProvider.notifier)
                  .rememberPrefixes(selected, items)
                  .catchError((Object _) {});
            },
      movieControls: LibraryFilterSummary(
        source: onlyRegular ? MovieSource.regular : null,
        onlyRegular: onlyRegular,
      ),
    );
  }
}

class MakerPicker extends ConsumerStatefulWidget {
  const MakerPicker({
    super.key,
    this.series = false,
    this.selected,
    required this.onSelected,
    this.enabled = true,
  });
  final bool enabled;
  final ValueChanged<String?> onSelected;
  final bool series;
  final String? selected;
  @override
  ConsumerState<MakerPicker> createState() => _MakerPickerState();
}

class _MakerPickerState extends ConsumerState<MakerPicker> {
  String keyword = '';
  String get label => widget.series ? '系列' : '制作商';
  Future<void> rename(MakerEntry entry) async {
    var draft = entry.alias;
    final value = await showDialog<String>(
      context: context,
      builder: (context) {
        final media = MediaQuery.of(context);
        final compact = media.size.height - media.viewInsets.bottom < 220;
        return AlertDialog(
          scrollable: true,
          insetPadding: EdgeInsets.symmetric(
            horizontal: 24,
            vertical: compact ? 8 : 12,
          ),
          contentPadding: compact
              ? const EdgeInsets.fromLTRB(16, 8, 16, 0)
              : const EdgeInsets.fromLTRB(24, 20, 24, 24),
          actionsPadding: compact
              ? const EdgeInsets.fromLTRB(8, 0, 8, 8)
              : const EdgeInsets.fromLTRB(24, 0, 24, 24),
          title: compact ? null : const Text('修改显示名'),
          content: TextFormField(
            initialValue: draft,
            onChanged: (value) => draft = value,
            autofocus: true,
            maxLength: 32,
            decoration: InputDecoration(
              counterText: compact ? '' : null,
              labelText: entry.maker.name,
              hintText: '留空恢复原名',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, draft),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    if (value == null || !mounted) return;
    try {
      await ref
          .read(makerFollowsProvider.notifier)
          .rename(entry.maker.id, value);
    } catch (e) {
      if (mounted) _error(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state =
        ref.watch(makerFollowsProvider).asData?.value ?? const MakerFollows();
    final prefix = widget.series ? 'javbus:series:' : 'javbus:studio:';
    final entries = state.entries.values
        .where((e) => e.followed && e.maker.id.startsWith(prefix))
        .toList();
    final selected = widget.selected?.startsWith(prefix) == true
        ? widget.selected
        : null;
    final visible = entries
        .where(
          (e) => '${e.displayName} ${e.maker.name} ${e.prefixes.join(' ')}'
              .toLowerCase()
              .contains(keyword.trim().toLowerCase()),
        )
        .toList();
    final hidden = entries.where(
      (e) => e.maker.id == selected && !visible.contains(e),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (entries.isNotEmpty || keyword.isNotEmpty) ...[
          FilterSearch(
            hint: '搜索$label',
            onChanged: (v) => setState(() => keyword = v),
          ),
          const SizedBox(height: 8),
        ],
        if (entries.isNotEmpty || selected != null)
          Wrap(
            spacing: 8,
            children: [
              ContentTag(
                label: '全部$label',
                selected: selected == null,
                onPressed: widget.enabled
                    ? () => widget.onSelected(null)
                    : null,
              ),
              for (final entry in [...hidden, ...visible])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Tooltip(
                        message: entry.maker.name,
                        child: ContentTag(
                          label: entry.prefixes.isEmpty
                              ? entry.displayName
                              : '${entry.displayName} · ${entry.prefixes.join(' / ')}',
                          selected: entry.maker.id == selected,
                          onPressed: widget.enabled
                              ? () => widget.onSelected(entry.maker.id)
                              : null,
                        ),
                      ),
                    ),
                    if (entry.maker.id == selected)
                      IconButton(
                        tooltip: '修改显示名',
                        onPressed: widget.enabled ? () => rename(entry) : null,
                        icon: const Icon(FLucideIcons.pencil, size: 16),
                      ),
                  ],
                ),
            ],
          ),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              keyword.isEmpty ? '还没有收藏的$label' : '没有匹配的$label',
              style: TextStyle(color: context.theme.colors.mutedForeground),
            ),
          ),
      ],
    );
  }
}
