import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/platform_actions.dart';
import '../../shared/data/download_link.dart';
import '../../shared/data/magnet_link.dart';
import '../../shared/widgets/copy_feedback.dart';
import 'forum_magnets.dart';

Future<void> openPostMagnet(
  BuildContext context,
  WidgetRef ref,
  String link,
) async {
  String? message;
  try {
    final platform = ref.read(platformActionsProvider);
    if (isMagnetLink(link)) {
      await platform.openMagnet(link);
    } else {
      await platform.openDownloadLink(link);
    }
  } on MissingPluginException {
    message = '当前平台暂不支持打开此类链接，可长按复制';
  } on PlatformException catch (error) {
    message = error.code == 'no_handler'
        ? '未找到可处理此类链接的应用，可长按复制'
        : '无法打开应用，请重试或复制链接';
  } on Object {
    message = '无法打开应用，请重试或复制链接';
  }
  if (context.mounted && message != null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

Future<void> confirmBtHash(
  BuildContext context,
  WidgetRef ref,
  String value,
) async {
  final hash = btHashValue(value);
  if (hash == null) return;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('按 BT 哈希打开？'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(hash),
            const SizedBox(height: 16),
            const Text(
              '这串字符也可能是文件校验值。仅在确认它是 BT 种子哈希时，转换为磁力并交给下载工具；不代表资源已确认或可以下载。',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('打开下载工具'),
        ),
      ],
    ),
  );
  if (accepted == true && context.mounted) {
    await openPostMagnet(context, ref, 'magnet:?xt=urn:btih:$hash');
  }
}

Future<void> showPostMagnets(BuildContext context, List<ForumMagnet> items) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .72,
        child: ScaffoldMessenger(child: _MagnetSheet(items: items)),
      ),
    );

class _MagnetSheet extends ConsumerStatefulWidget {
  const _MagnetSheet({required this.items});
  final List<ForumMagnet> items;
  @override
  ConsumerState<_MagnetSheet> createState() => _MagnetSheetState();
}

class _MagnetSheetState extends ConsumerState<_MagnetSheet> {
  bool copying = false, opening = false;
  Future<void> copy(String value) async {
    if (copying) return;
    setState(() => copying = true);
    try {
      await copyText(context, value);
    } finally {
      if (mounted) {
        setState(() => copying = false);
      }
    }
  }

  Future<void> open(String link) async {
    if (opening) return;
    setState(() => opening = true);
    if (btHashValue(link) != null) {
      await confirmBtHash(context, ref, link);
    } else {
      await openPostMagnet(context, ref, link);
    }
    if (mounted) setState(() => opening = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final confirmed = widget.items
        .where((item) => !item.isHashCandidate)
        .toList();
    return Scaffold(
      backgroundColor: colors.background,
      bottomNavigationBar: confirmed.isEmpty
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FButton(
                  onPress: copying
                      ? null
                      : () => copy(confirmed.map((i) => i.link).join('\n')),
                  child: Text('复制全部（${confirmed.length}）'),
                ),
              ),
            ),
      body: SafeArea(
        top: false,
        bottom: widget.items.isEmpty,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 20, right: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '本页链接 · ${widget.items.length}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(FLucideIcons.x),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '当前已加载内容',
                  style: TextStyle(fontSize: 12, color: colors.mutedForeground),
                ),
              ),
            ),
            Expanded(
              child: widget.items.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          '当前已加载内容中未发现下载链接或疑似 BT 哈希',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: widget.items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final item = widget.items[index];
                        return Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            border: Border.all(color: colors.border),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.name ?? '${item.type} ${index + 1}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${item.type} · ${item.source}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.mutedForeground,
                                ),
                              ),
                              const SizedBox(height: 4),
                              if (item.isHashCandidate) ...[
                                SelectableText(item.link),
                                const SizedBox(height: 8),
                                const Text('附近有 BT 哈希提示，仍需确认。'),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    TextButton(
                                      onPressed: copying
                                          ? null
                                          : () => copy(item.link),
                                      child: const Text('复制原文'),
                                    ),
                                    TextButton(
                                      onPressed: opening
                                          ? null
                                          : () => open(item.link),
                                      child: const Text('转为磁力并打开'),
                                    ),
                                  ],
                                ),
                              ] else
                                Semantics(
                                  link: true,
                                  child: InkWell(
                                    onTap: opening
                                        ? null
                                        : () => open(item.link),
                                    onLongPress: copying
                                        ? null
                                        : () => copy(item.link),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minHeight: 48,
                                      ),
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          item.link,
                                          style: TextStyle(
                                            color: colors.primary,
                                            decoration:
                                                TextDecoration.underline,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class PostMagnetButton extends StatelessWidget {
  const PostMagnetButton({super.key, required this.onPressed});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '识别下载链接',
    onPressed: onPressed,
    icon: const Icon(FLucideIcons.magnet, semanticLabel: '识别下载链接'),
  );
}
