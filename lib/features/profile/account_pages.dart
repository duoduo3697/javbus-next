import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'site_account_pages.dart';

class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(profileProvider).asData?.value;
    return account?.signedIn == true
        ? SiteAccountOverview(
            key: ValueKey(account!.owner),
            uid: account.data['uid'] as String,
          )
        : const PageFrame(
            title: '账号详情',
            child: AccountRequired(child: SizedBox.shrink()),
          );
  }
}

class AccountFormPage extends ConsumerWidget {
  const AccountFormPage({super.key, required this.kind});
  final String kind;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(profileProvider).asData?.value.owner;
    return SiteFormPage(key: ValueKey('$owner:$kind'), kind: kind);
  }
}

class AccountDetailPage extends ConsumerWidget {
  const AccountDetailPage({super.key, required this.permissions});
  final bool permissions;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(profileProvider).asData?.value.owner;
    return SiteRecordsPage(
      key: ValueKey('$owner:$permissions'),
      permissions: permissions,
    );
  }
}
