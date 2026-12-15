import 'maker_follow_widgets.dart';

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/catalog_source.dart';
import '../javdb/supplement_state.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/catalog_image_provider.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/content_tag.dart';
import 'movie_gallery.dart';
import 'movie_resources.dart';
import '../../shared/widgets/app_menu.dart';

class MovieDetail extends StatefulWidget {
  const MovieDetail({
    super.key,
    required this.item,
    this.sources = const [],
    this.onSource,
  });
  final CatalogItem item;
  final List<CatalogItem> sources;
  final ValueChanged<CatalogItem>? onSource;
  @override
  State<MovieDetail> createState() => _MovieDetailState();
}

class _MovieDetailState extends State<MovieDetail> {
  bool expanded = false;
  final summaryKey = GlobalKey(),
      scrollKey = GlobalKey(),
      resourcesKey = GlobalKey();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('影片详情'),
      actions: [
        FavoriteButton(id: widget.item.id, item: widget.item),
        const SizedBox(width: 8),
      ],
    ),
    body: LayoutBuilder(
      builder: (context, constraints) {
        final split = AppLayout.useSplit(context, constraints.maxWidth);
        final summary = _MovieSummary(
          key: summaryKey,
          item: widget.item,
          sources: widget.sources,
          onSource: widget.onSource,
          expanded: expanded,
          split: split,
          onExpand: () => setState(() => expanded = !expanded),
        );
        final related = widget.item.movieInfo?.relatedMovies ?? <CatalogItem>[];
        final media = NotificationListener<OverscrollIndicatorNotification>(
          onNotification: (notification) {
            // Stretching the poster grid can expose bright clipped image edges.
            if (notification.depth == 0 && !notification.leading) {
              notification.disallowIndicator();
            }
            return false;
          },
          child: CustomScrollView(
            key: scrollKey,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (!split) SliverToBoxAdapter(child: summary),
              ..._previews(widget.item),
              MovieResourcesSliver(key: resourcesKey, movie: widget.item),
              if (related.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: const Padding(
                    padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
                    child: _Heading('相关影片'),
                  ),
                ),
                ItemGrid(items: related),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        );
        if (!split) return media;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 42,
                  child: SingleChildScrollView(
                    hitTestBehavior: HitTestBehavior.opaque,
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: summary,
                  ),
                ),
                VerticalDivider(width: 1, color: context.theme.colors.border),
                Expanded(flex: 58, child: media),
              ],
            ),
          ),
        );
      },
    ),
  );

  List<Widget> _previews(CatalogItem item) {
    final images = item.movieInfo?.images ?? <MovieImage>[];
    if (images.isEmpty || item.pageUrl == null) return [];
    return [
      SliverToBoxAdapter(
        child: _detailWidth(
          const Padding(
            padding: EdgeInsets.only(top: 20, bottom: 12),
            child: _Heading('预览图'),
          ),
        ),
      ),
      SliverLayoutBuilder(
        builder: (context, constraints) => SliverPadding(
          padding: EdgeInsets.symmetric(
            horizontal: math.max(20, (constraints.crossAxisExtent - 680) / 2),
          ),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 16 / 9,
            ),
            itemCount: images.length,
            itemBuilder: (context, index) => Semantics(
              button: true,
              label: '查看预览图 ${index + 1}',
              child: InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        MovieGallery(item: item, initialIndex: index),
                  ),
                ),
                child: CatalogImage(
                  url: images[index].fullSize,
                  fallbackUrl: images[index].thumbnail,
                  referer: item.pageUrl!,
                  aspectRatio: 16 / 9,
                  maxDecodeWidth: 720,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
        ),
      ),
    ];
  }
}

Widget _detailWidth(Widget child) => Center(
  child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 720),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: SizedBox(width: double.infinity, child: child),
    ),
  ),
);

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
  );
}

class _MovieCover extends ConsumerWidget {
  const _MovieCover({required this.item});
  final CatalogItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = item.movieInfo?.fullCoverUrl ?? item.coverUrl;
    if (url == null || item.pageUrl == null) {
      return const SizedBox(
        height: 100,
        child: Center(child: Icon(FLucideIcons.imageOff)),
      );
    }
    final size = ref
        .watch(catalogImageSizeProvider((url: url, referer: item.pageUrl!)))
        .asData
        ?.value;
    final ratio = size == null ? 1.8 : size.width / size.height;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          constraints.maxWidth,
          MediaQuery.sizeOf(context).height * .45 * ratio,
        );
        return Center(
          child: SizedBox(
            width: width,
            height: width / ratio,
            child: Semantics(
              button: true,
              label: '查看封面大图',
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MovieGallery.cover(item: item),
                  ),
                ),
                child: CatalogImage(
                  url: url,
                  fallbackUrl: item.coverUrl,
                  referer: item.pageUrl!,
                  aspectRatio: null,
                  fit: BoxFit.contain,
                  maxDecodeWidth: 1440,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MovieSummary extends ConsumerWidget {
  const _MovieSummary({
    super.key,
    required this.item,
    required this.expanded,
    required this.onExpand,
    required this.split,
    this.sources = const [],
    this.onSource,
  });
  final CatalogItem item;
  final List<CatalogItem> sources;
  final ValueChanged<CatalogItem>? onSource;
  final bool expanded, split;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = item.movieInfo;
    final source = ref.watch(supplementAvailableProvider)
        ? catalogSource(item.id, full: true)
        : null;
    final fields = {...?info?.fields, '来源': ?source};
    final code = fields['识别码'];
    final title = code == null
        ? item.displayTitle
        : item.displayTitle.replaceFirst(
            RegExp('^${RegExp.escape(code)}\\s+'),
            '',
          );
    final identifier = code ?? item.subtitle;
    return _detailWidth(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _MovieCover(item: item),
            const SizedBox(height: 12),
            if (identifier.isNotEmpty) ...[
              Text(
                identifier,
                style: TextStyle(
                  fontSize: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Text(
              title,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
            if (fields.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final field in fields.entries.where((f) => f.key != '识别码'))
                _MovieField(
                  label: field.key,
                  value: field.value,
                  link: info?.vendors[field.key],
                  onTap:
                      field.key == '来源' &&
                          sources.length > 1 &&
                          onSource != null
                      ? () async {
                          final revision = ref
                              .read(supplementSessionProvider)
                              ?.revision;
                          final picked = await chooseAppMenu<CatalogItem>(
                            context,
                            label: '查看其他来源',
                            items: [
                              for (final record in sources)
                                AppMenuItem(
                                  value: record,
                                  label: catalogSource(record.id, full: true)!,
                                  selected: record.id == item.id,
                                ),
                            ],
                          );
                          if (context.mounted &&
                              ref.read(supplementAvailableProvider) &&
                              ref.read(supplementSessionProvider)?.revision ==
                                  revision &&
                              picked != null &&
                              picked.id != item.id) {
                            onSource!(picked);
                          }
                        }
                      : null,
                  trailing:
                      {'制作商', '发行商', '系列'}.contains(field.key) &&
                          info?.vendors[field.key]?.id.startsWith('javbus:') ==
                              true &&
                          info?.vendors[field.key] != null
                      ? MakerFollowButton(
                          maker: info!.vendors[field.key]!,
                          item: item,
                        )
                      : null,
                ),
            ],
            if (info != null &&
                (info.actresses.isNotEmpty || info.performers.isNotEmpty)) ...[
              const SizedBox(height: 16),
              const _Heading('演员'),
              const SizedBox(height: 8),
              _MovieCast(
                item: item,
                expanded: expanded,
                onExpand: onExpand,
                split: split,
              ),
            ],
            if (item.tags.isNotEmpty) ...[
              const SizedBox(height: 16),
              const _Heading('类型'),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 0,
                children: [
                  for (final tag in item.tags)
                    if (info?.genres.where((g) => g.name == tag).firstOrNull
                        case final CatalogGenre genre)
                      ContentTag(
                        label: tag,
                        onPressed: () => openGenre(context, genre),
                      )
                    else
                      ContentTag(label: tag),
                ],
              ),
            ],
            if (info == null && item.body.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                item.body,
                style: const TextStyle(fontSize: 15, height: 1.6),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MovieField extends StatelessWidget {
  const _MovieField({
    required this.label,
    required this.value,
    this.link,
    this.trailing,
    this.onTap,
  });
  final String label, value;
  final CatalogVendor? link;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width:
                76 *
                math.max(1, MediaQuery.textScalerOf(context).scale(13) / 13),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: context.theme.colors.mutedForeground,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: link == null && onTap == null
                    ? context.theme.colors.foreground
                    : context.theme.colors.primary,
              ),
            ),
          ),
          if (link != null || onTap != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 2),
              child: Icon(
                FLucideIcons.chevronRight,
                size: 14,
                color: context.theme.colors.primary,
              ),
            ),
        ],
      ),
    );
    final row = ConstrainedBox(
      key: ValueKey('movie-field-$label'),
      constraints: const BoxConstraints(minHeight: 48),
      child: Align(alignment: Alignment.centerLeft, child: content),
    );
    final clickable = onTap != null
        ? InkWell(onTap: onTap, child: row)
        : link == null
        ? row
        : Semantics(
            link: true,
            child: InkWell(
              onTap: () => openVendor(context, link!, label),
              child: row,
            ),
          );
    return trailing == null
        ? clickable
        : Row(
            children: [
              Expanded(child: clickable),
              trailing!,
            ],
          );
  }
}

class _MovieCast extends StatelessWidget {
  const _MovieCast({
    required this.item,
    required this.expanded,
    required this.onExpand,
    required this.split,
  });
  final CatalogItem item;
  final bool expanded, split;
  final VoidCallback onExpand;
  @override
  Widget build(BuildContext context) {
    final actors = item.movieInfo!.actresses;
    final names = {
      for (final actor in actors) ...[actor.title, actor.displayTitle],
    };
    final entries = <({CatalogItem? actor, String name})>[
      for (final actor in actors) (actor: actor, name: actor.displayTitle),
      for (final name in item.movieInfo!.performers.where(
        (name) => !names.contains(name),
      ))
        (actor: null, name: name),
    ];
    final shown = expanded ? entries : entries.take(4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = math.max(
              1,
              MediaQuery.textScalerOf(context).scale(14) / 14,
            );
            final columns = constraints.maxWidth >= (split ? 360 : 520) * scale
                ? 2
                : 1;
            final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 0,
              children: [
                for (final entry in shown)
                  SizedBox(
                    width: width,
                    child: _ActorRow(
                      key: ValueKey(entry.actor?.id ?? entry.name),
                      actor: entry.actor,
                      name: entry.name,
                      referer: item.pageUrl,
                    ),
                  ),
              ],
            );
          },
        ),
        if (entries.length > 4)
          TextButton.icon(
            key: const ValueKey('movie-cast-toggle'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: () {
              final collapsing = expanded;
              onExpand();
              if (collapsing) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (context.mounted) {
                    Scrollable.ensureVisible(context, alignment: .1);
                  }
                });
              }
            },
            icon: Icon(
              expanded ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
              size: 16,
            ),
            label: Text(expanded ? '收起演员' : '展开全部 ${entries.length} 位演员'),
          ),
      ],
    );
  }
}

class _ActorRow extends StatelessWidget {
  const _ActorRow({
    super.key,
    required this.actor,
    required this.name,
    required this.referer,
  });
  final CatalogItem? actor;
  final String name;
  final String? referer;
  @override
  Widget build(BuildContext context) {
    final person = actor;
    final body = Row(
      children: [
        ExcludeSemantics(
          child: _ActorPortrait(actor: person, name: name, referer: referer),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(name, style: const TextStyle(fontSize: 14, height: 1.4)),
        ),
        if (person != null)
          const Padding(
            padding: EdgeInsets.only(left: 4),
            child: Icon(FLucideIcons.chevronRight, size: 12),
          ),
      ],
    );
    return Row(
      children: [
        Expanded(
          child: person == null
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: body,
                )
              : Semantics(
                  link: true,
                  child: InkWell(
                    onTap: () => openItem(context, person),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: body,
                      ),
                    ),
                  ),
                ),
        ),
        if (person != null)
          SizedBox.square(
            dimension: 48,
            child: FavoriteButton(id: person.id, item: person),
          ),
      ],
    );
  }
}

class _ActorPortrait extends ConsumerWidget {
  const _ActorPortrait({
    required this.actor,
    required this.name,
    required this.referer,
  });
  final CatalogItem? actor;
  final String name;
  final String? referer;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = ColoredBox(
      color: context.theme.colors.muted,
      child: Center(
        child: Text(
          name.isEmpty ? '演' : String.fromCharCode(name.runes.first),
          style: TextStyle(
            fontSize: 14,
            color: context.theme.colors.mutedForeground,
          ),
        ),
      ),
    );
    final url = actor?.coverUrl;
    final image = url == null || referer == null
        ? null
        : ref
              .watch(catalogImageProvider((url: url, referer: referer!)))
              .asData
              ?.value;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: 32,
        child: image == null
            ? fallback
            : Image.memory(
                image,
                cacheWidth: 128,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}
