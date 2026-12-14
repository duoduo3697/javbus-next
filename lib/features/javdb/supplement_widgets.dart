import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import 'supplement_state.dart';
import 'browse_page.dart';

class Fc2MovieFeed extends StatelessWidget {
  const Fc2MovieFeed({super.key, this.onlyFc2 = false});
  final bool onlyFc2;
  @override
  Widget build(BuildContext context) => const SupplementBrowseFeed(zone: 3);
}

/// The offline catalog keeps its records while an independently signed-in account
/// may open the same remote list and detail widgets.
class Fc2Page extends ConsumerWidget {
  const Fc2Page({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      title: const Text('影片'),
      actions: [
        IconButton(
          tooltip: '筛选影片',
          onPressed: () => showBrowseFilters(context, 3),
          icon: const Icon(FLucideIcons.slidersHorizontal),
        ),
        IconButton(
          tooltip: '搜索',
          onPressed: () => context.push('/search/online?source=fc2'),
          icon: const Icon(FLucideIcons.search),
        ),
      ],
    ),
    body: ref.watch(supplementAvailableProvider)
        ? const Fc2MovieFeed(onlyFc2: true)
        : const Center(child: StatusView(message: '当前内容暂不可用')),
  );
}
