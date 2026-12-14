import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import '../auth/auth_repository.dart';
import '../profile/profile_repository.dart';
import 'maker_follows.dart';
import 'library_filter_sheet.dart';

void _error(BuildContext context, Object error) {
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error is CatalogFailure ? error.message : '操作未完成，请重试'),
      ),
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

    return ContentFeed(
      key: PageStorageKey(('maker-library', profile?.owner, selected)),
      query: FeedQuery(ContentKind.movie, filter: selected),
      groupMoviesByDate: true,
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
    this.embedded = false,
    this.onSelected,
    this.enabled = true,
  });
  final bool embedded, enabled;
  final ValueChanged<String?>? onSelected;
  final bool series;
  final String? selected;
  @override
  ConsumerState<MakerPicker> createState() => _MakerPickerState();
}

class _MakerPickerState extends ConsumerState<MakerPicker> {
  String keyword = '';
  String get label => widget.series ? '系列' : '制作商';
  bool loading = false;
  String? error;
  Future<void> refresh() async {
    if (!mounted || loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await ref
          .read(makerFollowsProvider.notifier)
          .refresh(series: widget.series);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is CatalogFailure ? e.message : '制作商收藏刷新失败，已有内容已保留',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void select(String? id) {
    if (!widget.enabled) return;
    if (widget.onSelected != null) {
      widget.onSelected!(id);
    } else {
      Navigator.pop(context, (id: id));
    }
  }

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
    final entries = state.entries.values
        .where(
          (e) =>
              e.followed &&
              e.maker.id.startsWith(
                widget.series ? 'javbus:series:' : 'javbus:studio:',
              ) &&
              '${e.displayName} ${e.maker.name} ${e.prefixes.join(' ')}'
                  .toLowerCase()
                  .contains(keyword.toLowerCase()),
        )
        .toList();
    final list = ListView(
      shrinkWrap: widget.embedded,
      physics: widget.embedded
          ? const NeverScrollableScrollPhysics()
          : const AlwaysScrollableScrollPhysics(),
      children: [
        ListTile(
          title: Text('全部$label'),
          trailing:
              widget.selected == null ||
                  !widget.selected!.startsWith(
                    widget.series ? 'javbus:series:' : 'javbus:studio:',
                  )
              ? const Icon(Icons.check)
              : null,
          onTap: !widget.enabled ? null : () => select(null),
        ),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              keyword.isEmpty
                  ? '还没有收藏的$label\n可在影片详情的$label旁点击爱心'
                  : '没有匹配的$label',
              textAlign: TextAlign.center,
            ),
          ),
        for (final entry in entries)
          ListTile(
            title: Text(
              entry.prefixes.isEmpty
                  ? entry.displayName
                  : '${entry.displayName} · ${entry.prefixes.join(' / ')}',
            ),
            subtitle: (widget.series && entry.alias.isEmpty)
                ? null
                : Text(
                    [
                      if (entry.alias.isNotEmpty) entry.maker.name,
                      if (!widget.series)
                        entry.prefixes.isEmpty ? '选择后从近期作品识别番号前缀' : '近期作品前缀',
                    ].join(' · '),
                  ),
            leading: widget.selected == entry.maker.id
                ? const Icon(Icons.check)
                : null,
            trailing: IconButton(
              tooltip: '修改显示名',
              onPressed: widget.enabled ? () => rename(entry) : null,
              icon: const Icon(Icons.edit_outlined, size: 18),
            ),
            onTap: !widget.enabled ? null : () => select(entry.maker.id),
          ),
      ],
    );
    final content = Column(
      mainAxisSize: widget.embedded ? MainAxisSize.min : MainAxisSize.max,
      children: [
        ListTile(
          contentPadding: widget.embedded ? EdgeInsets.zero : null,
          title: Text(
            '收藏的$label',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          leading: IconButton(
            tooltip: '刷新收藏的$label',
            onPressed: loading || !widget.enabled ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
          trailing: widget.embedded
              ? null
              : IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
        ),
        if (!widget.embedded || entries.length > 6 || keyword.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.embedded ? 0 : 16),
            child: TextField(
              onChanged: (v) => setState(() => keyword = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: widget.series ? '搜索名称或显示名' : '搜索名称、显示名或番号前缀',
              ),
            ),
          ),
        if (loading) const LinearProgressIndicator(),
        if (error != null)
          ListTile(
            title: Text(error!),
            trailing: TextButton(onPressed: refresh, child: const Text('重试')),
          ),
        if (widget.embedded)
          list
        else
          Expanded(
            child: RefreshIndicator(onRefresh: refresh, child: list),
          ),
      ],
    );
    if (widget.embedded) return content;
    return SizedBox(
      height:
          (MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom) *
          .78,
      child: content,
    );
  }
}
