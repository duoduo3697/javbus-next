import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/platform_actions.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/content_widgets.dart';

/// Starts its one request when the existing detail reaches the resource area.
class MovieResourcesSliver extends ConsumerStatefulWidget {
  const MovieResourcesSliver({super.key, required this.movie});
  final CatalogItem movie;
  @override
  ConsumerState<MovieResourcesSliver> createState() =>
      _MovieResourcesSliverState();
}

class _MovieResourcesSliverState extends ConsumerState<MovieResourcesSliver> {
  Future<List<MovieResource>>? request;
  Future<List<MovieResource>> load() =>
      ref.read(catalogProvider).fetchResources(widget.movie);
  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      if (request == null && constraints.remainingCacheExtent > 0) {
        request = load();
      }
      if (request == null) {
        return const SliverToBoxAdapter(child: SizedBox(height: 180));
      }
      return FutureBuilder<List<MovieResource>>(
        future: request,
        builder: (context, snapshot) => SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: _resourceWidth(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '资源',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (snapshot.hasData)
                          Text(
                            '${snapshot.data!.length} 项',
                            style: TextStyle(
                              fontSize: 12,
                              color: context.theme.colors.mutedForeground,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Divider(height: 1, color: context.theme.colors.border),
                  ],
                ),
              ),
            ),
            if (snapshot.connectionState != ConnectionState.done)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else if (snapshot.hasError)
              SliverToBoxAdapter(
                child: _resourceWidth(
                  StatusView(
                    message: snapshot.error is CatalogFailure
                        ? (snapshot.error as CatalogFailure).message
                        : '资源加载失败，请重试',
                    action: '重试',
                    onAction: () => setState(() {
                      request = load();
                    }),
                  ),
                ),
              )
            else if (snapshot.data!.isEmpty)
              SliverToBoxAdapter(
                child: _resourceWidth(const StatusView(message: '暂时没有可用资源')),
              )
            else
              SliverList.builder(
                itemCount: snapshot.data!.length,
                itemBuilder: (context, index) {
                  final resource = snapshot.data![index];
                  return _resourceWidth(
                    _ResourceTile(
                      key: ValueKey(resource.magnet),
                      resource: resource,
                    ),
                  );
                },
              ),
          ],
        ),
      );
    },
  );
}

Widget _resourceWidth(Widget child) => Center(
  child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 720),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: SizedBox(width: double.infinity, child: child),
    ),
  ),
);

class _ResourceTile extends ConsumerStatefulWidget {
  const _ResourceTile({super.key, required this.resource});
  final MovieResource resource;
  @override
  ConsumerState<_ResourceTile> createState() => _ResourceTileState();
}

class _ResourceTileState extends ConsumerState<_ResourceTile> {
  bool busy = false;
  Future<void> act({required bool copy}) async {
    if (busy) return;
    setState(() => busy = true);
    String? message;
    try {
      if (copy) {
        await Clipboard.setData(ClipboardData(text: widget.resource.magnet));
        message = '磁力链接已复制';
      } else {
        await ref
            .read(platformActionsProvider)
            .openMagnet(widget.resource.magnet);
      }
    } on MissingPluginException {
      message = copy ? '复制失败，请重试' : '当前平台暂不支持打开磁力链接，可先复制';
    } on PlatformException catch (error) {
      message = copy
          ? '复制失败，请重试'
          : error.code == 'no_handler'
          ? '未找到可处理磁力链接的应用，可先复制链接'
          : '无法打开应用，请重试或复制链接';
    } catch (_) {
      message = copy ? '复制失败，请重试' : '无法打开应用，请重试或复制链接';
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (message != null) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final resource = widget.resource;
    final metadata = [
      ?resource.size,
      ?resource.date,
      ...resource.tags,
    ].join('  ·  ');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.theme.colors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  resource.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                if (metadata.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    metadata,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.theme.colors.mutedForeground,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '复制磁力',
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            visualDensity: VisualDensity.standard,
            onPressed: busy ? null : () => act(copy: true),
            icon: const Icon(FLucideIcons.copy, size: 20),
          ),
          IconButton(
            tooltip: '打开应用',
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            visualDensity: VisualDensity.standard,
            onPressed: busy ? null : () => act(copy: false),
            icon: const Icon(FLucideIcons.externalLink, size: 20),
          ),
        ],
      ),
    );
  }
}
