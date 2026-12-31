import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'pull_refresh.dart';
import '../data/catalog.dart';
import '../data/movie_sources.dart';
import '../state/app_state.dart';
import '../state/feed_controller.dart';
import 'catalog_image.dart';
import 'post_title_fonts.dart';
import 'movie_cards.dart';
import 'scroll_to_top.dart';
import 'content_tag.dart';
import 'film_group.dart';
import 'app_menu.dart';
import 'app_feedback.dart';
import '../../features/forum/forum_images.dart';
import '../../features/profile/profile_repository.dart';
import '../../features/library/movie_date_groups.dart';
import '../../features/javdb/supplement_favorite_button.dart';
import 'favorite_icon.dart';
import '../data/catalog_source.dart';
import '../../features/javdb/supplement_state.dart';

part 'item_grid.dart';
part 'content_feed.dart';
part 'post_tile.dart';

abstract final class AppLayout {
  static const splitWidth = 840.0;
  static bool useSplit(BuildContext context, double width) =>
      width >=
      splitWidth * math.max(1, MediaQuery.textScalerOf(context).scale(14) / 14);
}

class ModuleHeader extends StatelessWidget {
  const ModuleHeader({
    super.key,
    required this.tabs,
    this.controller,
    this.leading,
    this.onTabTap,
    this.compactFavoriteTabs = false,
    this.onSearch,
    this.scrollHints = false,
    this.showSearch = true,
    this.tabsKey,
  });
  final List<String> tabs;
  final TabController? controller;
  final Widget? leading;
  final ValueChanged<int>? onTabTap;
  final VoidCallback? onSearch;
  final bool scrollHints, compactFavoriteTabs;
  final bool showSearch;
  final Key? tabsKey;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    child: Row(
      children: [
        // Match the search slot so the tabs center on the whole header.
        SizedBox(
          width:
              compactFavoriteTabs &&
                  leading == null &&
                  MediaQuery.sizeOf(context).width < 600
              ? 8
              : 56,
          child: leading,
        ),
        Expanded(
          child: _ModuleTabs(
            scrollHints: scrollHints,
            child: TabBar(
              key: tabsKey,
              labelPadding:
                  compactFavoriteTabs && MediaQuery.sizeOf(context).width < 600
                  ? const EdgeInsets.symmetric(horizontal: 12)
                  : null,
              controller: controller,
              onTap: onTabTap,
              isScrollable: true,
              tabAlignment: TabAlignment.center,
              tabs: [for (final tab in tabs) Tab(text: tab)],
            ),
          ),
        ),
        SizedBox(
          width: 56,
          child: !showSearch
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: IconButton(
                    tooltip: '搜索',
                    onPressed: onSearch ?? () => context.push('/search'),
                    icon: const Icon(
                      FLucideIcons.search,
                      size: 24,
                      semanticLabel: '搜索',
                    ),
                  ),
                ),
        ),
      ],
    ),
  );
}

class _ModuleTabs extends StatefulWidget {
  const _ModuleTabs({required this.child, required this.scrollHints});
  final Widget child;
  final bool scrollHints;
  @override
  State<_ModuleTabs> createState() => _ModuleTabsState();
}

class _ModuleTabsState extends State<_ModuleTabs> {
  bool before = false, after = false;
  void update(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return;
    final left = metrics.extentBefore > 1, right = metrics.extentAfter > 1;
    if (left != before || right != after) {
      setState(() {
        before = left;
        after = right;
      });
    }
  }

  @override
  Widget build(BuildContext context) => !widget.scrollHints
      ? widget.child
      : NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) {
            update(n.metrics);
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              update(n.metrics);
              return false;
            },
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => LinearGradient(
                stops: const [0, .06, .94, 1],
                colors: [
                  before ? Colors.transparent : Colors.white,
                  Colors.white,
                  Colors.white,
                  after ? Colors.transparent : Colors.white,
                ],
              ).createShader(r),
              child: widget.child,
            ),
          ),
        );
}

class StatusView extends StatelessWidget {
  const StatusView({
    super.key,
    required this.message,
    this.action,
    this.onAction,
  });
  final String message;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            height: 1.5,
            color: context.theme.colors.mutedForeground,
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: 12),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            child: Text(action!),
          ),
        ],
      ],
    ),
  );
}

void openItem(BuildContext context, CatalogItem item, {MovieSources? sources}) {
  FocusManager.instance.primaryFocus?.unfocus();
  context.push(
    '${item.kind == ContentKind.post ? '/post' : '/item'}/${item.id}',
    extra: sources,
  );
}

void openGenre(BuildContext context, CatalogGenre genre) => context.push(
  '/genre/${Uri.encodeComponent(genre.id)}?title=${Uri.encodeQueryComponent(genre.name)}',
);

void openVendor(
  BuildContext context,
  CatalogVendor vendor,
  String role,
) => context.push(
  '/vendor/${Uri.encodeComponent(vendor.id)}?title=${Uri.encodeQueryComponent('$role · ${vendor.name}')}',
);

class MovieRangeSelect extends ConsumerWidget {
  const MovieRangeSelect({
    super.key,
    this.compact = false,
    this.source = MovieSource.regular,
    this.value,
    this.onChanged,
  });
  final bool compact;
  final MovieSource source;
  final MovieRange? value;
  final ValueChanged<MovieRange>? onChanged;
  @override
  Widget build(BuildContext context, WidgetRef ref) => compact
      ? select(context, ref)
      : Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: select(context, ref),
          ),
        );

  Widget select(BuildContext context, WidgetRef ref) =>
      AppMenuSelect<MovieRange>(
        label: '影片资源范围',
        filterTitle: '资源',
        value:
            value ??
            ref.watch<MovieRange>(
              source == MovieSource.fc2
                  ? fc2MovieRangeProvider
                  : movieRangeProvider,
            ),
        outlined: false,
        options: const [(MovieRange.all, '全部影片'), (MovieRange.magnet, '已有磁力')],
        onChanged: (value) async {
          if (onChanged != null) {
            onChanged!(value);
            return;
          }
          try {
            await ref
                .read(
                  source == MovieSource.fc2
                      ? fc2MovieRangeProvider.notifier
                      : movieRangeProvider.notifier,
                )
                .select(value);
          } catch (_) {
            if (context.mounted) {
              showAppFeedback(context, '影片范围未保存，请重试');
            }
          }
        },
      );
}

class FavoriteButton extends ConsumerStatefulWidget {
  const FavoriteButton({
    super.key,
    required this.id,
    this.item,
    this.iconSize = 24,
    this.controller,
  });
  final String id;
  final CatalogItem? item;
  final double iconSize;
  final FavoriteButtonController? controller;
  @override
  ConsumerState<FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends ConsumerState<FavoriteButton> {
  final localController = FavoriteButtonController();
  @override
  void dispose() {
    localController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isSupplementCatalogId(widget.id) && widget.item != null) {
      return SupplementFavoriteButton(
        item: widget.item!,
        iconSize: widget.iconSize,
        controller: widget.controller,
      );
    }
    final favorites = ref.watch(favoritesProvider);
    final selected =
        !favorites.isLoading &&
        (favorites.asData?.value.contains(widget.id) ?? false);
    final action = widget.controller ?? localController;
    return ListenableBuilder(
      listenable: action,
      builder: (context, _) {
        final busy = action.busy;
        return IconButton(
          tooltip: busy
              ? '正在保存收藏'
              : selected
              ? '取消收藏'
              : '收藏',
          onPressed: busy || favorites.isLoading
              ? null
              : () async {
                  action.setBusy(true);
                  try {
                    if (favorites.hasError) {
                      await ref.read(favoritesProvider.notifier).refresh();
                    } else {
                      await ref
                          .read(favoritesProvider.notifier)
                          .toggle(
                            widget.id,
                            item: widget.item,
                            value: !selected,
                          );
                    }
                  } catch (error) {
                    if (context.mounted) {
                      showAppFeedback(
                        context,
                        error is CatalogFailure ? error.message : '收藏未保存，请重试',
                      );
                    }
                  } finally {
                    action.setBusy(false);
                  }
                },
          icon: FavoriteIcon(
            selected: selected,
            busy: busy,
            size: widget.iconSize,
          ),
        );
      },
    );
  }
}
