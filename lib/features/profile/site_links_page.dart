import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/site_links.dart';
import '../../shared/widgets/content_tag.dart';
import 'profile_widgets.dart';

class SiteLinksPage extends ConsumerStatefulWidget {
  const SiteLinksPage({super.key});
  @override
  ConsumerState<SiteLinksPage> createState() => _SiteLinksPageState();
}

class _SiteLinksPageState extends ConsumerState<SiteLinksPage> {
  final input = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on Object {
      if (mounted) setState(() => error = '操作未完成，请检查网络或存储后重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add() => run(() async {
    await ref.read(siteLinksProvider).add(input.text);
    if (!mounted) return;
    input.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    inform(context, '域名已添加');
  });

  @override
  Widget build(BuildContext context) {
    final links = ref.read(siteLinksProvider);
    return PageFrame(
      title: '站内链接',
      maxWidth: 680,
      child: ListenableBuilder(
        listenable: links,
        builder: (context, _) => RefreshIndicator(
          onRefresh: () => run(() async {
            await links.refresh();
            if (context.mounted) inform(context, '域名已更新，历史地址仍保留');
          }),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(24),
            children: [
              const Text('帖子里的备用域名链接可直接打开对应页面，内容统一通过主域名访问，继续使用当前登录。'),
              const SizedBox(height: 24),
              FTextField(
                control: FTextFieldControl.managed(controller: input),
                label: const Text('添加域名'),
                hint: '例如 www.example.casa',
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enabled: !busy,
                onSubmit: (_) => add(),
              ),
              const SizedBox(height: 12),
              FButton(onPress: busy ? null : add, child: const Text('添加域名')),
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: LinearProgressIndicator(),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: TextStyle(color: context.theme.colors.destructive),
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              Text(
                '已识别域名 · ${links.domains.length}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final source in [
                    'main',
                    'manual',
                    'announcement',
                    'initial',
                  ])
                    ContentTag(
                      label: _source(source).label,
                      tone: _source(source).tone,
                      soft: true,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = (constraints.maxWidth / 160).floor().clamp(
                    1,
                    4,
                  );
                  final width =
                      (constraints.maxWidth - (columns - 1) * 8) / columns;
                  return Wrap(
                    spacing: 8,
                    children: [
                      for (final e in links.domains.entries)
                        SizedBox(
                          width: width,
                          child: Semantics(
                            label: '${_source(e.value.source).label}来源',
                            child: Tooltip(
                              message: e.key,
                              child: ContentTag(
                                label: e.key,
                                tone: _source(e.value.source).tone,
                                soft: true,
                                compact: true,
                                reserveDeleteSpace: true,
                                maxLines: 1,
                                enabled: !busy,
                                onDeleted: e.key == 'javbus.com'
                                    ? null
                                    : () => run(() => links.remove(e.key)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              const Text('点标签内的叉号可直接移除备用域名。主页再次公告时会重新收录。清理浏览缓存或退出登录不会清空此列表。'),
            ],
          ),
        ),
      ),
    );
  }
}

({String label, ContentTagTone tone}) _source(String source) =>
    switch (source) {
      'main' => (label: '主域名', tone: ContentTagTone.accent),
      'manual' => (label: '手动添加', tone: ContentTagTone.info),
      'announcement' => (label: '主页公告', tone: ContentTagTone.positive),
      _ => (label: '初始地址', tone: ContentTagTone.neutral),
    };
