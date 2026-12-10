import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/site_links.dart';
import '../data/platform_actions.dart';
import '../../features/library/javbus_client.dart';
import '../../features/profile/profile_widgets.dart';

Future<void> openSiteLink(BuildContext context, WidgetRef ref, Uri uri) async {
  if (!{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    inform(context, '链接地址无效');
    return;
  }
  final candidate = SiteLinks.candidateRoute(uri);
  if (candidate == null) {
    await _external(context, ref, uri);
    return;
  }
  if (JavbusClient.isSiteUri(uri)) {
    context.push(candidate);
    return;
  }
  final links = ref.read(siteLinksProvider);
  var route = links.route(uri);
  if (route == null && !links.recognizes(uri)) {
    try {
      await links.refresh();
    } on Object {
      // Saved aliases and explicit local registration remain available offline.
    }
    if (!context.mounted) return;
    route = links.route(uri);
    if (route == null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('识别为站内链接？'),
          content: Text(
            '${uri.host}\n\n该域名尚未收录。添加后，同类链接将在 App 内打开，内容仍通过主域名访问。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'external'),
              child: const Text('浏览器打开'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'add'),
              child: const Text('添加并打开'),
            ),
          ],
        ),
      );
      if (!context.mounted || choice == null) return;
      if (choice == 'add') {
        try {
          await links.add(uri.toString());
          route = links.route(uri);
        } on Object {
          if (context.mounted) inform(context, '域名未能保存，请重试');
          return;
        }
      }
    }
  }
  if (!context.mounted) return;
  if (route != null) {
    context.push(route);
    return;
  }
  await _external(context, ref, uri);
}

Future<void> _external(BuildContext context, WidgetRef ref, Uri uri) async {
  try {
    await ref.read(platformActionsProvider).openExternal(uri);
  } on Object {
    if (context.mounted) inform(context, '链接未能打开，请重试');
  }
}
