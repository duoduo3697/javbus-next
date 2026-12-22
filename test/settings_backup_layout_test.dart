import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:jnext/app/app.dart';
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
  Future<void> mount(
    WidgetTester tester,
    Size size, {
    bool dark = false,
    double scale = 1,
    String route = '/me/settings',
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
          localStoreProvider.overrideWithValue(MemoryBackupStore()),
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
    await tester.pumpAndSettle();
  }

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
  testWidgets(
    'backup editor keeps draft while rotating portrait-landscape-portrait and back returns to plans',
    (tester) async {
      await mount(
        tester,
        const Size(640, 960),
        scale: 1.3,
        route: '/me/backup',
      );
      await tester.tap(find.text('新建方案'));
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
        await tester.tap(find.text('新建方案'));
        await tester.pumpAndSettle();
        expect(find.text('previous-page-notice'), findsNothing);
        expect(rootTarget.isCurrent, isFalse);
        final parentTarget = AppFeedbackTarget(
          tester.element(find.byType(BackupPage, skipOffstage: false)),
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
      await tester.tap(find.text('新建方案'));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
