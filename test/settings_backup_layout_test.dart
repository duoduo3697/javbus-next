import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/backup/backup_models.dart';
import 'package:jnext/features/backup/backup_platform.dart';
import 'package:jnext/features/backup/backup_page.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/profile/settings_center.dart';
import 'package:jnext/features/profile/settings_components.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_profile_provider.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/app_feedback.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_detail_layout_test.dart'
    show AccountFixtureProfile, accountFields;
import 'support.dart';
import 'support/backup_fakes.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('jnext-settings-test-');
  });
  tearDown(() async {
    dismissAppFeedback();
    await root.delete(recursive: true);
  });
  Future<void> finishFileIO(WidgetTester tester, bool Function() done) async {
    // File-system futures need the real event loop between widget frames.
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(done(), isTrue);
  }

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    bool dark = false,
    double scale = 1,
    String route = '/me/settings',
    MemoryBackupStore? store,
    bool readFiles = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({'theme': dark ? 'dark' : 'light'});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          localStoreProvider.overrideWithValue(store ?? MemoryBackupStore()),
          catalogProvider.overrideWithValue(TestCatalogRepository()),
          backupPlatformProvider.overrideWithValue(FileBackupPlatform(root)),
          profileProvider.overrideWith(AccountFixtureProfile.new),
          siteProfileProvider('123').overrideWith(
            (_) async => const SiteProfile('123', '虚构示例用户', accountFields),
          ),
        ],
        child: JNextApp(initialLocation: route),
      ),
    );
    if (readFiles) {
      await finishFileIO(
        tester,
        () => tester
            .widgetList<SettingsRow>(find.byType(SettingsRow))
            .any((row) => row.title == '临时文件' && row.onTap != null),
      );
    }
    await tester.pumpAndSettle();
  }

  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1100),
    const Size(1194, 834),
  ]) {
    testWidgets('storage values align before and after cleanup $size', (
      tester,
    ) async {
      final dir = Directory('${root.path}/task-${'a' * 32}')..createSync();
      final temp = File('${dir.path}/part')..writeAsStringSync('test');
      await mount(
        tester,
        size,
        route: '/me/backup',
        dark: size.width > size.height,
        scale: 1.3,
        readFiles: true,
      );
      double edge(String label) {
        final row = find.ancestor(
          of: find.text(label),
          matching: find.byType(SettingsRow),
        );
        final value = tester.widget<SettingsRow>(row).value!;
        return tester
            .getTopRight(find.descendant(of: row, matching: find.text(value)))
            .dx;
      }

      for (final row in tester.widgetList<SettingsRow>(
        find.byType(SettingsRow),
      )) {
        expect(row.icon, isNotNull);
      }
      expect(edge('临时文件'), edge('备份文件'));
      await tester.ensureVisible(find.text('临时文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('临时文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(temp.existsSync(), isTrue);
      await tester.tap(find.text('临时文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理'));
      await finishFileIO(
        tester,
        () =>
            !temp.existsSync() &&
            tester
                .widgetList<SettingsRow>(find.byType(SettingsRow))
                .any(
                  (row) =>
                      row.title == '临时文件' &&
                      row.onTap == null &&
                      row.value != '—',
                ),
      );
      await tester.pumpAndSettle();
      expect(temp.existsSync(), isFalse);
      expect(edge('临时文件'), edge('备份文件'));
    });
  }
  testWidgets(
    'missing backup refreshes on resume and only forgets the selected record',
    (tester) async {
      final store = MemoryBackupStore();
      final file = File('${root.path}/visible.jnext')
        ..writeAsStringSync('test');
      final plan = BackupPlan(
        id: backupId(),
        name: '示例方案',
        owners: const ['device'],
        modules: const ['settings'],
        folder: 'dir',
        lastFile: file.path,
        files: [
          {
            'name': 'visible.jnext',
            'file': file.path,
            'at': '2026-01-01T01:00:00Z',
            'bytes': 4,
          },
        ],
      );
      store.values['backup/plan/${plan.id}'] = jsonEncode(plan.toJson());
      await mount(
        tester,
        const Size(390, 844),
        route: '/me/backup',
        store: store,
      );
      expect(find.text('visible.jnext'), findsNothing);
      await tester.tap(find.text('恢复'));
      await tester.pumpAndSettle();
      expect(find.text('新建备份方案'), findsNothing);
      expect(find.text('visible.jnext'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final moved = file.renameSync('${root.path}/moved.jnext');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('visible.jnext'), findsNothing);
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('备份文件'));
      await tester.pumpAndSettle();
      expect(find.text('原位置未找到文件'), findsOneWidget);
      await tester.tap(find.text('仅移除记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('原位置未找到文件'), findsOneWidget);
      await tester.tap(find.text('仅移除记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅移除记录').last);
      await tester.pumpAndSettle();
      expect(find.text('暂无已登记的备份文件'), findsOneWidget);
      expect(moved.readAsStringSync(), 'test');
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(834, 1194),
    const Size(960, 640),
    const Size(1194, 834),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'A settings single portrait column and distinct profile entry $size dark=$dark',
        (tester) async {
          await mount(tester, size, dark: dark);
          expect(find.byType(SettingsCenter), findsOneWidget);
          expect(find.text('账号安全'), findsOneWidget);
          expect(find.text('个人信息'), findsWidgets);
          if (size.width < size.height) {
            final avatar = find.byType(SettingsAvatar).first;
            expect(tester.getSize(avatar).width, 44);
            final card = find
                .ancestor(
                  of: avatar,
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is Material &&
                        w.borderRadius == BorderRadius.circular(16),
                  ),
                )
                .first;
            expect(
              tester.getSize(card).height,
              size.shortestSide >= 600 ? 88 : 84,
            );
            final groups = tester
                .widgetList<SettingsGroup>(find.byType(SettingsGroup))
                .toList();
            expect(groups, hasLength(4));
            final boxes = find
                .byType(SettingsGroup)
                .evaluate()
                .map((e) => e.renderObject!.paintBounds.size.width)
                .toList();
            expect(boxes.toSet(), hasLength(1));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  for (final scale in [1.0, 1.3]) {
    testWidgets(
      'OPPO 8.8 landscape uses measured A navigation at scale $scale',
      (tester) async {
        await mount(
          tester,
          const Size(960, 640),
          scale: scale,
          route: '/me/backup',
        );
        final row = find.widgetWithText(SettingsNavigationRow, '个人信息');
        expect(row, findsOneWidget);
        expect(tester.getSize(row).width, 244);
        expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
        final icon = find.descendant(
          of: row,
          matching: find.byIcon(FLucideIcons.userRound),
        );
        expect(tester.widget<Icon>(icon).size, 16);
        expect(tester.getTopLeft(icon).dx - tester.getTopLeft(row).dx, 10);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: row, matching: find.text('个人信息')),
              )
              .style!
              .fontSize,
          14,
        );
        expect(find.byType(BackupPage), findsOneWidget);
        expect(tester.getRect(find.byType(BackupPage)).left, 280);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final size in [const Size(834, 1194), const Size(1194, 834)]) {
    for (final route in ['/me/account', '/me/backup']) {
      testWidgets('approved adaptive column and value inset $size $route', (
        tester,
      ) async {
        await mount(tester, size, route: route);
        final group = find.byType(SettingsGroup).first;
        expect(
          tester.getSize(group).width,
          size.width < size.height ? 564 : 624,
        );
        if (route == '/me/account') {
          final value = find.byWidgetPredicate(
            (w) => w is SelectableText && w.data == '保密',
          );
          expect(
            tester.getRect(group).right - tester.getRect(value).right,
            closeTo(15, 2),
          );
        }
      });
    }
  }
  for (final scale in [1.0, 1.3]) {
    testWidgets('OPPO sidebar reveals the current destination at $scale', (
      tester,
    ) async {
      await mount(
        tester,
        const Size(960, 640),
        scale: scale,
        route: '/me/about',
      );
      final selected = find.widgetWithText(SettingsNavigationRow, '关于 JNext');
      expect(selected.hitTestable(), findsOneWidget);
      expect(tester.widget<SettingsNavigationRow>(selected).selected, isTrue);
      await tester.tap(selected);
      await tester.pumpAndSettle();
      expect(selected.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('tablet home heading aligns with the centered card column', (
    tester,
  ) async {
    await mount(tester, const Size(834, 1194));
    expect(
      tester.getTopLeft(find.text('设置')).dx,
      tester.getTopLeft(find.byType(SettingsGroup).first).dx,
    );
  });
  testWidgets(
    'phone avatar opens personal information without security/privacy duplicates',
    (tester) async {
      await mount(tester, const Size(390, 844));
      await tester.tap(find.text('个人信息'));
      await tester.pumpAndSettle();
      expect(find.text('示例'), findsNothing);
      expect(find.text('个人信息'), findsOneWidget);
      expect(find.text('账号安全'), findsNothing);
      expect(find.text('隐私设置'), findsNothing);
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsCenter), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [
    const Size(393, 852),
    const Size(852, 393),
    const Size(834, 1194),
    const Size(1194, 834),
  ]) {
    testWidgets('five content choices and independent originals $size', (
      tester,
    ) async {
      await mount(
        tester,
        size,
        route: '/me/backup',
        dark: size.width > size.height,
        scale: size.height < 450 ? 1.3 : 1,
      );
      await tester.tap(find.text('备份'));
      await tester.pumpAndSettle();
      expect(find.text('从其他位置选择文件'), findsNothing);
      await tester.tap(find.text('新建备份方案'));
      await tester.pumpAndSettle();
      expect(find.text('备份范围'), findsNothing);
      await tester.ensureVisible(find.text('备份内容'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('备份内容'));
      await tester.pumpAndSettle();
      expect(find.text('图片收藏'), findsOneWidget);
      expect(find.text('站内收藏快照'), findsNothing);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('图片原文件'), findsOneWidget);
      expect(find.text('视频原文件'), findsOneWidget);
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .where((box) => box.value == false)
            .length,
        2,
      );
      await tester.tap(find.text('图片原文件'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('确定'),
        170,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('含图片原文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'backup editor keeps draft while rotating portrait-landscape-portrait and back returns to plans',
    (tester) async {
      await mount(
        tester,
        const Size(640, 960),
        scale: 1.3,
        route: '/me/backup',
      );
      await tester.tap(find.text('备份'));
      await tester.pumpAndSettle();
      expect(find.text('从其他位置选择文件'), findsNothing);
      await tester.tap(find.text('新建备份方案'));
      await tester.pumpAndSettle();
      expect(find.byType(BackupPlanEditor), findsOneWidget);
      final input = find.byType(EditableText).first;
      await tester.enterText(input, '保留中的方案');
      await tester.pump();
      tester.view.physicalSize = const Size(960, 640);
      await tester.pumpAndSettle();
      expect(find.text('保留中的方案'), findsOneWidget);
      tester.view.physicalSize = const Size(640, 960);
      await tester.pumpAndSettle();
      expect(find.text('保留中的方案'), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      expect(find.byType(BackupPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [const Size(390, 844), const Size(1194, 834)]) {
    testWidgets(
      'settings nested navigation clears feedback and late results $size',
      (tester) async {
        await mount(tester, size, route: '/me/backup');
        final rootTarget = AppFeedbackTarget(
          tester.element(find.byType(BackupPage)),
        );
        rootTarget.show('previous-page-notice');
        await tester.pump();
        await tester.tap(find.text('备份'));
        await tester.pumpAndSettle();
        expect(find.text('从其他位置选择文件'), findsNothing);
        await tester.tap(find.text('新建备份方案'));
        await tester.pumpAndSettle();
        expect(find.text('previous-page-notice'), findsNothing);
        expect(rootTarget.isCurrent, isFalse);
        final parentTarget = AppFeedbackTarget(
          tester.element(find.byType(BackupPage, skipOffstage: false).last),
        );
        final editor = tester.element(find.byType(BackupPlanEditor));
        showAppFeedback(editor, 'editor-notice');
        await tester.pump();
        Navigator.of(editor).pop();
        await tester.pumpAndSettle();
        expect(find.text('editor-notice'), findsNothing);
        expect(parentTarget.isCurrent, isFalse);
        parentTarget.show('late-result');
        await tester.pump();
        expect(find.text('late-result'), findsNothing);
        expect(find.byType(BackupPage), findsOneWidget);
      },
    );
  }
  testWidgets(
    'a settings detail opened directly has a safe return destination',
    (tester) async {
      await mount(tester, const Size(390, 844), route: '/me/backup');
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      expect(find.text('设置'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'large text settings and backup preview remain scrollable without overflow',
    (tester) async {
      await mount(
        tester,
        const Size(390, 844),
        scale: 1.6,
        route: '/me/backup',
      );
      await tester.tap(find.text('备份'));
      await tester.pumpAndSettle();
      expect(find.text('从其他位置选择文件'), findsNothing);
      await tester.tap(find.text('新建备份方案'));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
