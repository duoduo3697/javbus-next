import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import 'supplement_state.dart';

/// Guest routes may expose only the independently verified supplementary scope.
class SupplementAccess extends ConsumerWidget {
  const SupplementAccess({super.key, required this.child, this.allowed = true});
  final Widget child;
  final bool allowed;
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      allowed && ref.watch(supplementAvailableProvider)
      ? child
      : Scaffold(
          appBar: AppBar(title: const Text('访问页面')),
          body: Center(
            child: StatusView(
              message: '此页面需要有效登录',
              action: '返回影视',
              onAction: () => context.go('/'),
            ),
          ),
        );
}
