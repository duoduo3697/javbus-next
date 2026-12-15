import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/content_widgets.dart';
import '../javdb/supplement_state.dart';

class ActressDetail extends ConsumerStatefulWidget {
  const ActressDetail({super.key, required this.item, this.onRefresh});
  final CatalogItem item;
  final Future<void> Function()? onRefresh;
  @override
  ConsumerState<ActressDetail> createState() => _ActressDetailState();
}

class _ActressDetailState extends ConsumerState<ActressDetail> {
  // Reparent the same feed when rotating, retaining loaded works and pagination.
  var worksKey = GlobalKey();
  @override
  void didUpdateWidget(ActressDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) worksKey = GlobalKey();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      appBar: AppBar(
        title: const Text('演员资料'),
        actions: [
          FavoriteButton(id: item.id, item: item),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final wide = constraints.maxWidth >= 840 * math.max(1, scale);
          final works = ContentFeed(
            key: worksKey,
            onRefresh: widget.onRefresh,
            query: FeedQuery(ContentKind.movie, filter: item.id),
            fixedMovieRange: item.id.startsWith('javdb:')
                ? ref.watch(fc2MovieRangeProvider)
                : null,
            initialPage: item.actressInfo?.firstWorks,
            initialError: item.actressInfo?.worksError,
            initialMovieRange: item.actressInfo?.worksRange ?? MovieRange.all,
            emptyMessage: '暂时没有可见作品',
            movieControls: Padding(
              padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                children: [
                  Text(
                    '出演作品',
                    key: ValueKey('actor-works-heading'),
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  MovieRangeSelect(
                    compact: true,
                    source: item.id.startsWith('javdb:')
                        ? MovieSource.fc2
                        : MovieSource.regular,
                  ),
                ],
              ),
            ),
            headerSlivers: [
              if (!wide) SliverToBoxAdapter(child: _ActorProfile(item: item)),
            ],
          );
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 224,
                          child: RefreshIndicator(
                            onRefresh: widget.onRefresh ?? () async {},
                            child: SizedBox.expand(
                              child: SingleChildScrollView(
                                hitTestBehavior: HitTestBehavior.opaque,
                                key: PageStorageKey('actor-profile-${item.id}'),
                                physics: const AlwaysScrollableScrollPhysics(),
                                child: _ActorProfile(item: item, sidebar: true),
                              ),
                            ),
                          ),
                        ),
                        VerticalDivider(
                          width: 1,
                          color: context.theme.colors.border,
                        ),
                        Expanded(child: works),
                      ],
                    )
                  : works,
            ),
          );
        },
      ),
    );
  }
}

class _ActorProfile extends StatelessWidget {
  const _ActorProfile({required this.item, this.sidebar = false});
  final CatalogItem item;
  final bool sidebar;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final portrait = SizedBox.square(
      key: const ValueKey('actor-portrait'),
      dimension: 80,
      child: item.coverUrl != null && item.pageUrl != null
          ? CatalogImage(
              url: item.coverUrl!,
              referer: item.pageUrl!,
              aspectRatio: 1,
              maxDecodeWidth: 256,
              maxDecodeHeight: 256,
              borderRadius: BorderRadius.circular(12),
            )
          : DecoratedBox(
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                FLucideIcons.userRound,
                color: colors.mutedForeground,
              ),
            ),
    );
    final name = Text(
      item.displayTitle,
      key: const ValueKey('actor-name'),
      style: const TextStyle(
        fontSize: 24,
        height: 1.3,
        fontWeight: FontWeight.w700,
      ),
    );
    final fields =
        item.actressInfo?.fields.entries.toList() ??
        <MapEntry<String, String>>[];
    return Padding(
      key: const ValueKey('actor-profile'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sidebar) ...[
            portrait,
            const SizedBox(height: 12),
            name,
          ] else
            Row(
              children: [
                portrait,
                const SizedBox(width: 16),
                Expanded(child: name),
              ],
            ),
          if (fields.isNotEmpty) ...[
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final columns = constraints.maxWidth >= 520 * math.max(1, scale)
                    ? 2
                    : 1;
                return Wrap(
                  spacing: 24,
                  children: [
                    for (final field in fields)
                      SizedBox(
                        width:
                            (constraints.maxWidth - (columns - 1) * 24) /
                            columns,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: colors.border),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 56 * scale,
                                child: Text(
                                  field.key,
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.5,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  field.value,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
