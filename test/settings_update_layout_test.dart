import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/profile/settings_components.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_profile_provider.dart';
import 'package:jnext/features/update/app_update.dart';
import 'package:jnext/features/update/update_about_page.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/app_feedback.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_detail_layout_test.dart'
    show AccountFixtureProfile, accountFields;
import 'support.dart';
import 'support/settings_update_fixture.dart';

Future<void> mountAbout(
  WidgetTester tester,
  Size size, {
  double scale = 1,
  bool dark = false,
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
        localStoreProvider.overrideWithValue(MemoryStore()),
        catalogProvider.overrideWithValue(TestCatalogRepository()),
        profileProvider.overrideWith(AccountFixtureProfile.new),
        siteProfileProvider('123').overrideWith(
          (_) async => const SiteProfile('123', '虚构用户', accountFields),
        ),
        appInfoProvider.overrideWith((_) async => {'version': '0.1.114+115'}),
        appUpdateProvider.overrideWith(SettingsUpdateFixture.new),
      ],
      child: const JNextApp(initialLocation: '/me/about'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(dismissAppFeedback);
  testWidgets('iOS update result leaves the installation channel open', (
    tester,
  ) async {
    await mountAbout(tester, const Size(390, 844));
    await tester.tap(find.text('版本与更新'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(VersionUpdatePage)),
    );
    final controller =
        container.read(appUpdateProvider.notifier) as SettingsUpdateFixture;
    controller.show('iosAvailable');
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v0.1.115'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.textContaining('AltStore'), findsNothing);
    expect(find.text('下载 APK'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  for (final (size, scale) in [
    (const Size(390, 844), 1.0),
    (const Size(960, 640), 1.3),
    (const Size(640, 960), 1.6),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'approved about links and single update actions at $size/$scale dark=$dark',
        (tester) async {
          await mountAbout(tester, size, scale: scale, dark: dark);
          final about = find.byType(UpdateAboutPage);
          expect(
            find.descendant(of: about, matching: find.byType(SettingsRow)),
            findsNWidgets(3),
          );
          for (final label in ['版本与更新', '许可与开源声明', '反馈与建议']) {
            expect(find.text(label), findsOneWidget);
          }
          expect(find.text('检查更新'), findsNothing);
          await tester.tap(find.text('版本与更新'));
          await tester.pumpAndSettle();
          final page = find.byType(VersionUpdatePage);
          expect(page, findsOneWidget);
          final headingStyle = DefaultTextStyle.of(
            tester.element(find.text('版本与更新')),
          ).style;
          expect(headingStyle.fontSize, 21);
          expect(headingStyle.fontWeight, FontWeight.w600);
          expect(headingStyle.letterSpacing, -.4);
          expect(
            tester.getSize(find.byType(BackButton).last).shortestSide,
            greaterThanOrEqualTo(48),
          );
          expect(
            find.descendant(of: page, matching: find.byType(OutlinedButton)),
            findsNothing,
          );
          expect(
            find.descendant(of: page, matching: find.byType(FilledButton)),
            findsNothing,
          );
          expect(
            find.ancestor(
              of: find.text('检查更新'),
              matching: find.byType(InkWell),
            ),
            findsOneWidget,
          );
          await tester.tap(find.text('检查更新'));
          await tester.pumpAndSettle();
          expect(find.text('当前已是最新版本'), findsOneWidget);
          await tester.pump(const Duration(seconds: 4));
          await tester.pumpAndSettle();
          expect(find.text('当前已是最新版本'), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byType(BackButton).last);
          await tester.pumpAndSettle();
          expect(find.byType(UpdateAboutPage), findsOneWidget);
        },
      );
    }
  }
  testWidgets(
    'version actions preserve failed, busy, download, pause and install flows',
    (tester) async {
      await mountAbout(tester, const Size(960, 640));
      await tester.tap(find.text('版本与更新'));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(VersionUpdatePage)),
      );
      final controller =
          container.read(appUpdateProvider.notifier) as SettingsUpdateFixture;
      controller.show('failure');
      await tester.pump();
      expect(find.text('暂时无法读取发布信息，请稍后重试'), findsOneWidget);
      controller.show('checking');
      await tester.pump();
      final check = tester.widget<SettingsRow>(
        find.widgetWithText(SettingsRow, '检查更新'),
      );
      expect(check.onTap, isNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      controller.show('available');
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.text('版本说明', findRichText: true), findsOneWidget);
      expect(find.text('图示'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(MarkdownBody),
          matching: find.byType(Image),
        ),
        findsNothing,
      );
      await tester.ensureVisible(find.text('下载 APK'));
      await tester.tap(find.text('下载 APK'));
      await tester.pump();
      expect(controller.calls.last, 'start');
      await tester.ensureVisible(find.text('暂停下载'));
      await tester.tap(find.text('暂停下载'));
      await tester.pumpAndSettle();
      expect(controller.calls.last, 'pause');
      expect(find.text('继续下载'), findsOneWidget);
      controller.show('complete');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('安装更新'));
      await tester.tap(find.text('安装更新'));
      await tester.pumpAndSettle();
      expect(controller.calls.last, 'install');
      expect(tester.takeException(), isNull);
    },
  );
}
