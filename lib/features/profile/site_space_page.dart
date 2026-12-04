import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/content_widgets.dart';
import '../auth/auth_repository.dart';
import '../forum/forum_images.dart';
import 'javbus_my_content_repository.dart';
import 'my_content_repository.dart';
import 'my_content_list.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'site_account_pages.dart';

class SiteSpacePage extends ConsumerWidget {
  const SiteSpacePage({super.key, required this.uid, this.details = false});
  final String uid;
  final bool details;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(siteProfileProvider(uid));
    final owner = ref.watch(profileProvider).asData?.value.owner ?? 'guest';
    return DefaultTabController(
      length: 2,
      child: PageFrame(
        title: details ? '个人资料' : '个人空间',
        maxWidth: details ? 960 : double.infinity,
        actions: [
          TextButton.icon(
            onPressed: () => context.push('/me/chat/javbus:user:$uid'),
            icon: const Icon(Icons.mail_outline),
            label: const Text('私信'),
          ),
        ],
        child: data.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: StatusView(
              message: e is CatalogFailure ? e.message : '资料读取失败',
              action: '重试',
              onAction: () => ref.invalidate(siteProfileProvider(uid)),
            ),
          ),
          data: (p) => details
              ? ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    SectionCard(
                      title: p.name,
                      children: [
                        for (final e in p.fields.entries)
                          InfoRow(e.key, e.value),
                      ],
                    ),
                  ],
                )
              : Column(
                  children: [
                    Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 960),
                        child: ListTile(
                          key: const ValueKey('space-profile'),
                          contentPadding: const EdgeInsets.all(20),
                          leading: ForumAvatar(
                            name: p.name,
                            url: p.avatar,
                            referer:
                                'https://www.javbus.com/forum/home.php?mod=space&uid=$uid&do=profile',
                            size: 56,
                          ),
                          title: Text(p.name),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () =>
                              context.push('/space/javbus:user:$uid/details'),
                        ),
                      ),
                    ),
                    centerTabs(['主题', '回复']),
                    Expanded(
                      child: TabBarView(
                        children: [
                          for (final kind in [
                            MyContentKind.topic,
                            MyContentKind.reply,
                          ])
                            MyContentList(
                              key: ValueKey('$owner:$uid:${kind.name}'),
                              kind: kind,
                              owner: owner,
                              repository: SiteSpaceContentRepository(
                                ref.watch(authRepositoryProvider)!,
                                uid,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
