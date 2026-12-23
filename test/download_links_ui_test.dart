import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/shared/widgets/app_panel.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/forum/forum_magnets.dart';
import 'package:jnext/features/forum/post_magnet_sheet.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'forum_live_flow_test.dart' show mount;
import 'forum_live_test.dart' show ForumFixtureSite, threadFixture;
import 'support.dart';

import 'download_link_test.dart'
    show fixtureBtHash, fixtureEd2k, fixtureThunder;

class DownloadPlatform extends PlatformActions {
  final opened = <String>[];
  @override
  Future<void> openMagnet(String link) async {
    opened.add(link);
  }

  @override
  Future<void> openDownloadLink(String link) async {
    opened.add(link);
  }
}

Future<void> showLinks(
  WidgetTester tester,
  DownloadPlatform platform, {
  bool dark = false,
}) async {
  final theme = dark ? AppTheme.dark : AppTheme.light;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [platformActionsProvider.overrideWithValue(platform)],
      child: MaterialApp(
        theme: AppTheme.material(theme),
        builder: (_, child) => FTheme(data: theme, child: child!),
        home: FTheme(
          data: theme,
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showPostMagnets(context, [
                    const ForumMagnet(fixtureEd2k, '来自 #1 楼'),
                    ForumMagnet(fixtureThunder(), '来自 #1 楼'),
                    const ForumMagnet(
                      'magnet:?xt=urn:btih:${'abcdef0123456789abcdef0123456789abcdef0123'}',
                      '来自 #1 楼',
                    ),
                    const ForumMagnet(fixtureBtHash, '来自 #2 楼'),
                  ]),
                  child: const Text('测试链接汇总'),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('测试链接汇总'));
  await tester.pumpAndSettle();
  expect(find.byType(AppPanelHeader), findsOneWidget);
  expect(find.byType(AppPanelFooter), findsOneWidget);
  expect(find.byTooltip('关闭').hitTestable(), findsOneWidget);
}

void main() {
  testWidgets(
    'an isolated selected hash offers explicit confirmation but is not auto-collected',
    (tester) async {
      final site = ForumFixtureSite()
        ..threadMarkup = threadFixture(next: false)
            .replaceFirst('<p>虚构首楼正文 <b>重点内容</b></p>', '<p>$fixtureBtHash</p>');
      addTearDown(site.transport.close);
      await mount(tester, site, MemoryStore(), const Size(412, 892));
      await tester.tap(find.byType(PostTile).first);
      await tester.pumpAndSettle();
      await tester.longPress(find.text(fixtureBtHash, findRichText: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选中复制'));
      await tester.pumpAndSettle();
      expect(find.text('按 BT 哈希打开'), findsOneWidget);
      await tester.tap(find.text('按 BT 哈希打开'));
      await tester.pumpAndSettle();
      expect(find.text('按 BT 哈希打开？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets('protocol list and hash confirmation fit $size dark=$dark', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final platform = DownloadPlatform();
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await showLinks(tester, platform, dark: dark);
        expect(find.text('已加载链接 · 4'), findsOneWidget);
        await tester.tap(find.text('复制全部（3）'));
        await tester.pumpAndSettle();
        expect(copied!.split('\n'), [
          fixtureEd2k,
          fixtureThunder(),
          'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef0123',
        ]);
        expect(copied, isNot(contains(fixtureBtHash)));
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('转为磁力并打开'),
          200,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('转为磁力并打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('转为磁力并打开'));
        await tester.pumpAndSettle();
        expect(find.text('按 BT 哈希打开？'), findsOneWidget);
        expect(platform.opened, isEmpty);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(platform.opened, isEmpty);
        await tester.tap(find.text('复制原文'));
        await tester.pumpAndSettle();
        expect(copied, fixtureBtHash);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        await tester.tap(find.text('转为磁力并打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('打开下载工具'));
        await tester.pumpAndSettle();
        expect(platform.opened, ['magnet:?xt=urn:btih:$fixtureBtHash']);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('ed2k and thunder list taps pass unchanged to external handler', (
    tester,
  ) async {
    final platform = DownloadPlatform();
    await showLinks(tester, platform);
    await tester.tap(find.text(fixtureEd2k));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text(fixtureThunder()),
      120,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text(fixtureThunder()));
    await tester.pumpAndSettle();
    expect(platform.opened, [fixtureEd2k, fixtureThunder()]);
  });
}
