import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:jnext/shared/widgets/app_feedback.dart';
import 'package:jnext/shared/widgets/feedback_session_boundary.dart';

import 'supplement_test.dart' show supplement;

Future<void> mountFeedback(
  WidgetTester tester,
  WidgetBuilder builder, {
  bool dark = false,
  bool accessible = false,
}) => tester.pumpWidget(
  MaterialApp(
    navigatorObservers: [AppFeedbackObserver()],
    theme: AppTheme.material(dark ? AppTheme.dark : AppTheme.light),
    home: FTheme(
      data: dark ? AppTheme.dark : AppTheme.light,
      child: MediaQuery(
        data: MediaQueryData(
          size: tester.view.physicalSize,
          accessibleNavigation: accessible,
        ),
        child: Scaffold(body: Builder(builder: builder)),
      ),
    ),
  ),
);

void main() {
  tearDown(dismissAppFeedback);

  testWidgets('success cannot cover an error; duplicate results do not queue', (
    tester,
  ) async {
    late BuildContext context;
    await mountFeedback(tester, (c) {
      context = c;
      return const SizedBox();
    });
    showAppFeedback(context, '未能收藏图片，请重试');
    await tester.pump();
    final old = tester.element(find.text('未能收藏图片，请重试'));
    showAppFeedback(context, '未能收藏图片，请重试');
    showAppFeedback(context, '已复制', kind: AppFeedbackKind.success);
    await tester.pump();
    expect(tester.element(find.text('未能收藏图片，请重试')), same(old));
    expect(find.text('已复制'), findsNothing);
    await tester.pump(const Duration(milliseconds: 3001));
    await tester.pump();
    expect(find.text('未能收藏图片，请重试'), findsNothing);
    expect(find.text('已复制'), findsNothing);
    showAppFeedback(context, '已收藏到应用', kind: AppFeedbackKind.success);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1401));
    await tester.pump();
    expect(find.text('已收藏到应用'), findsNothing);
  });

  testWidgets('navigation boundary rejects a result captured before an await', (
    tester,
  ) async {
    late AppFeedbackTarget target;
    await mountFeedback(tester, (c) {
      target = AppFeedbackTarget(c);
      return const SizedBox();
    });
    target.show('旧失败');
    await tester.pump();
    dismissAppFeedback();
    target.show('迟到成功', kind: AppFeedbackKind.success);
    await tester.pump();
    expect(find.text('旧失败'), findsNothing);
    expect(find.text('迟到成功'), findsNothing);
  });

  testWidgets(
    'an imperative viewer route invalidates notices and its caller result',
    (tester) async {
      late BuildContext context;
      await mountFeedback(tester, (c) {
        context = c;
        return const SizedBox();
      });
      final target = AppFeedbackTarget(context);
      target.show('旧页失败');
      await tester.pump();
      final route = Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('查看器')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('旧页失败'), findsNothing);
      Navigator.of(context).pop();
      await route;
      await tester.pumpAndSettle();
      target.show('迟到结果');
      await tester.pump();
      expect(find.text('迟到结果'), findsNothing);
    },
  );

  testWidgets(
    'session change clears feedback and rejects its late completion',
    (tester) async {
      final f = (await tester.runAsync(() => supplement()))!;
      late AppFeedbackTarget target;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [supplementSessionProvider.overrideWithValue(f.session)],
          child: MaterialApp(
            home: FTheme(
              data: AppTheme.light,
              child: FeedbackSessionBoundary(
                child: Scaffold(
                  body: Builder(
                    builder: (context) {
                      target = AppFeedbackTarget(context);
                      return const SizedBox();
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      target.show('旧会话失败');
      await tester.pump();
      final captured = target;
      await tester.runAsync(() => f.session.logout());
      captured.show('迟到成功', kind: AppFeedbackKind.success);
      await tester.pump();
      expect(find.text('旧会话失败'), findsNothing);
      expect(find.text('迟到成功'), findsNothing);
    },
  );

  testWidgets('the new reply action remains reachable in the shared feedback', (
    tester,
  ) async {
    late BuildContext context;
    var opened = false;
    await mountFeedback(tester, (c) {
      context = c;
      return const SizedBox();
    });
    showAppFeedback(
      context,
      '回复已发布',
      kind: AppFeedbackKind.info,
      actionLabel: '查看新回复',
      onAction: () => opened = true,
    );
    await tester.pump();
    await tester.tap(find.text('查看新回复'));
    await tester.pump();
    expect(opened, isTrue);
    expect(find.text('回复已发布'), findsNothing);
  });

  for (final dark in [false, true]) {
    for (final size in [
      const Size(320, 700),
      const Size(844, 390),
      const Size(800, 1280),
      const Size(1280, 800),
    ]) {
      testWidgets('feedback fits $size dark=$dark and enlarged text', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        late BuildContext context;
        var taps = 0;
        await mountFeedback(tester, (c) {
          context = c;
          return Center(
            child: TextButton(
              onPressed: () => taps++,
              child: const Text('继续操作'),
            ),
          );
        }, dark: dark);
        showAppFeedback(context, '未能收藏图片，请重试');
        await tester.pump();
        final box = tester.getRect(find.byKey(const ValueKey('app-feedback')));
        expect(box.left, greaterThanOrEqualTo(16));
        expect(box.right, lessThanOrEqualTo(size.width - 16));
        expect(box.bottom, lessThanOrEqualTo(size.height - 80));
        await tester.tap(find.text('继续操作'));
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'landscape feedback stays above the keyboard without a navigation gap',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(844, 390);
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      late BuildContext context;
      await mountFeedback(tester, (c) {
        context = c;
        return const SizedBox();
      });
      showAppFeedback(context, '未能收藏图片，请重试');
      await tester.pump();
      final bounds = tester.getRect(find.byKey(const ValueKey('app-feedback')));
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.bottom, lessThanOrEqualTo(130));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('accessible success remains available for ten seconds', (
    tester,
  ) async {
    late BuildContext context;
    await mountFeedback(tester, (c) {
      context = c;
      return const SizedBox();
    }, accessible: true);
    showAppFeedback(context, '已复制', kind: AppFeedbackKind.success);
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('已复制'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('已复制'), findsNothing);
  });
}
