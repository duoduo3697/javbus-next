import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/widgets/app_panel.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/profile/appearance_menu.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/app_menu.dart';

Finder get menu => find.byKey(const ValueKey('app-menu-surface'));
Finder option(String label) =>
    find.descendant(of: menu, matching: find.text(label));

Widget frame(Widget child, {bool dark = false}) {
  final theme = dark ? AppTheme.dark : AppTheme.light;
  return FTheme(
    data: theme,
    child: MaterialApp(
      theme: AppTheme.material(theme),
      home: Scaffold(body: SafeArea(child: child)),
    ),
  );
}

class RetryTheme extends ThemeController {
  bool fail = true;
  @override
  Future<void> select(ThemeMode mode) async {
    if (fail) throw StateError('preference unavailable');
    await super.select(mode);
  }
}

void main() {
  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'action menu keeps its title, close target and scrollable choices at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        int? result;
        final label = '旅行影像' * 20;
        await tester.pumpWidget(
          frame(
            Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    result = await chooseAppMenu<int>(
                      context,
                      label: label,
                      items: [
                        for (var i = 1; i <= 20; i++)
                          AppMenuItem(value: i, label: '文件 $i'),
                      ],
                    );
                  },
                  child: const Text('打开文件菜单'),
                ),
              ),
            ),
            dark: size.width > size.height,
          ),
        );
        Future<void> open() async {
          await tester.tap(find.text('打开文件菜单'));
          await tester.pumpAndSettle();
        }

        await open();
        expect(find.byType(AppPanelHeader), findsOneWidget);
        expect(option(label), findsOneWidget);
        expect(tester.getSize(find.byTooltip('关闭')), const Size(48, 48));
        final rect = tester.getRect(menu);
        if (size.shortestSide < 600) {
          expect(rect.width, size.width.clamp(0, 560));
          expect(rect.bottom, size.height);
          final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
          expect(
            (sheet.shape! as RoundedRectangleBorder).borderRadius,
            const BorderRadius.vertical(top: Radius.circular(24)),
          );
        } else {
          expect(find.byType(BottomSheet), findsNothing);
          expect(rect.width, 360);
        }
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(result, isNull);
        await open();
        await tester.ensureVisible(option('文件 20'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('关闭').hitTestable(), findsOneWidget);
        await tester.tap(option('文件 20'));
        await tester.pumpAndSettle();
        expect(result, 20);
        expect(menu, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'equal-width filter survives rotation and large text at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        var selected = '', changes = 0;
        await tester.pumpWidget(
          frame(
            Padding(
              padding: const EdgeInsets.all(20),
              child: StatefulBuilder(
                builder: (context, setState) => Align(
                  alignment: Alignment.topLeft,
                  child: AppMenuSelect<String>(
                    key: const ValueKey('filter'),
                    label: '选择分类',
                    value: selected,
                    options: const [
                      ('', '全部分类'),
                      ('交流', '交流'),
                      ('日本', '日本'),
                      ('韩国', '韩国'),
                      ('欧美', '欧美'),
                      ('国产', '国产'),
                      ('动漫游戏', '动漫游戏'),
                    ],
                    onChanged: (value) => setState(() {
                      selected = value;
                      changes++;
                    }),
                  ),
                ),
              ),
            ),
            dark: size.width > size.height,
          ),
        );
        await tester.tap(find.byTooltip('选择分类'));
        await tester.pumpAndSettle();
        final trigger = find.byKey(const ValueKey('filter'));
        expect(tester.getRect(menu).width, tester.getRect(trigger).width);
        expect(tester.getRect(menu).left, tester.getRect(trigger).left);
        expect(find.byIcon(FLucideIcons.check), findsNothing);
        expect(option('选择分类'), findsNothing);
        expect(find.byTooltip('关闭'), findsNothing);
        tester.view.physicalSize = Size(size.height, size.width);
        await tester.pumpAndSettle();
        expect(tester.getRect(menu).width, tester.getRect(trigger).width);
        expect(tester.getRect(menu).left, tester.getRect(trigger).left);
        expect(tester.getRect(menu).bottom, lessThanOrEqualTo(size.width - 12));
        await tester.ensureVisible(option('动漫游戏'));
        await tester.tap(option('动漫游戏'));
        await tester.pumpAndSettle();
        expect(selected, '动漫游戏');
        expect(changes, 1);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.ensureVisible(option('动漫游戏'));
        await tester.tap(option('动漫游戏'));
        await tester.pumpAndSettle();
        expect(changes, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('scope menu retains keyboard focus and avoids its inset', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      frame(
        Column(
          children: [
            TextField(focusNode: focus),
            AppMenuSelect<String>(
              label: '搜索范围',
              value: 'library',
              options: const [('library', '片源库'), ('forum', '论坛')],
              onChanged: (_) {},
              outlined: false,
            ),
          ],
        ),
      ),
    );
    await tester.showKeyboard(find.byType(TextField));
    await tester.tap(find.byTooltip('搜索范围'));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    expect(tester.getRect(menu).bottom, lessThanOrEqualTo(520));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('controlled form selection can reject a group switch', (
    tester,
  ) async {
    var selected = 'base', accept = false, calls = 0;
    await tester.pumpWidget(
      frame(
        StatefulBuilder(
          builder: (context, setState) => Padding(
            padding: const EdgeInsets.all(20),
            child: AppSelectField<String>(
              value: selected,
              decoration: const InputDecoration(labelText: '资料分组'),
              options: const [('base', '基本资料'), ('contact', '联系方式')],
              onChanged: (value) {
                calls++;
                if (accept) setState(() => selected = value!);
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('基本资料'));
    await tester.pumpAndSettle();
    await tester.tap(option('联系方式'));
    await tester.pumpAndSettle();
    expect(find.text('基本资料'), findsOneWidget);
    expect(selected, 'base');
    accept = true;
    await tester.tap(find.text('基本资料'));
    await tester.pumpAndSettle();
    await tester.tap(option('联系方式'));
    await tester.pumpAndSettle();
    expect(find.text('联系方式'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets(
    'appearance failure keeps choice and offers retry in the same menu',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            themeProvider.overrideWith(RetryTheme.new),
          ],
          child: frame(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppearanceMenu(context),
                child: const Text('外观设置'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('外观设置'));
      await tester.pumpAndSettle();
      await tester.tap(option('深色'));
      await tester.pumpAndSettle();
      expect(find.text('外观设置未保存，请重试'), findsOneWidget);
      expect(find.byIcon(FLucideIcons.check), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppearanceMenu)),
      );
      expect(container.read(themeProvider), ThemeMode.system);
      (container.read(themeProvider.notifier) as RetryTheme).fail = false;
      await tester.tap(option('深色'));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(container.read(themeProvider), ThemeMode.dark);
    },
  );

  testWidgets('action panel is dismissible without executing any row', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      frame(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final value = await chooseAppMenu<String>(
                context,
                label: '评论操作',
                items: const [AppMenuItem(value: 'copy', label: '复制全部')],
              );
              if (value != null) calls++;
            },
            child: const Text('长按菜单'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('长按菜单'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(calls, 0);
  });

  testWidgets('an open menu follows an external theme change', (tester) async {
    final dark = ValueNotifier(false);
    addTearDown(dark.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: dark,
        builder: (_, value, _) => frame(
          AppMenuSelect<String>(
            label: '选择分类',
            value: '',
            options: const [('', '全部分类'), ('交流', '交流')],
            onChanged: (_) {},
          ),
          dark: value,
        ),
      ),
    );
    await tester.tap(find.byTooltip('选择分类'));
    await tester.pumpAndSettle();
    expect(tester.widget<Material>(menu).color, AppTheme.light.colors.card);
    dark.value = true;
    await tester.pumpAndSettle();
    expect(tester.widget<Material>(menu).color, AppTheme.dark.colors.card);
    expect(tester.takeException(), isNull);
  });
}
