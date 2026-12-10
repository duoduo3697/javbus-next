// Offline device fixture: use only on an isolated AVD, restore lib/main.dart afterwards.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_magnets.dart';
import 'package:jnext/features/forum/post_magnet_sheet.dart';
import 'package:jnext/shared/data/platform_actions.dart';

const hash = '0000000000000000000000000000000000000000';
const ed2k = 'ed2k://|file|Fixture.bin|1|00000000000000000000000000000000|/';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    await const PlatformActions().syncTheme('system');
    await const PlatformActions().finishLaunch();
  });
  runApp(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.material(AppTheme.light),
        darkTheme: AppTheme.material(AppTheme.dark),
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            child: FTheme(
              data: dark ? AppTheme.dark : AppTheme.light,
              child: child!,
            ),
          );
        },
        home: const _Fixture(),
      ),
    ),
  );
}

class _Fixture extends ConsumerWidget {
  const _Fixture();
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('离线下载链接夹具')),
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: () => showPostMagnets(context, [
              const ForumMagnet(ed2k, '来自 #1 楼'),
              ForumMagnet(
                'thunder://${base64.encode(utf8.encode('AAhttps://files.example.invalid/Fixture.binZZ'))}',
                '来自 #1 楼',
              ),
              const ForumMagnet('magnet:?xt=urn:btih:$hash', '来自 #1 楼'),
              const ForumMagnet(hash, '来自 #2 楼'),
            ]),
            child: const Text('链接汇总'),
          ),
          TextButton(
            onPressed: () => confirmBtHash(context, ref, hash),
            child: const Text('孤立哈希确认'),
          ),
        ],
      ),
    ),
  );
}
