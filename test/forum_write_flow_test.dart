import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/widgets/app_panel.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/forum_editor.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/forum_write_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'forum_write_test.dart';

Future<void> mountWriter(
  WidgetTester tester,
  WriteFixture f,
  Size size, {
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({'mainEntry': '/forum'});
  final prefs = await SharedPreferences.getInstance();
  final read = JavbusForumRepository(f.transport);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(f.store),
        authRepositoryProvider.overrideWithValue(f.auth),
        forumReadRepositoryProvider.overrideWithValue(read),
        forumWriteRepositoryProvider.overrideWithValue(f.repo),
        catalogProvider.overrideWithValue(
          JavbusCatalogRepository(f.store, client: f.transport, forum: read),
        ),
        forumMediaLoaderProvider.overrideWithValue(
          (_, _, _) async => base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==',
          ),
        ),
      ],
      child: const JNextApp(initialLocation: '/post/javbus:post:101'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'reply starts at one line, grows with text and shrinks on deletion',
    (tester) async {
      final f = WriteFixture();
      addTearDown(f.close);
      await mountWriter(tester, f, const Size(412, 892));
      await tester.tap(find.byTooltip('写回复'));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('reply-input'));
      expect(find.byType(AppPanelHeader), findsOneWidget);
      expect(find.byType(AppPanelFooter), findsOneWidget);
      expect(
        tester.widget<BottomSheet>(find.byType(BottomSheet)).enableDrag,
        isFalse,
      );
      await tester.tapAt(const Offset(8, 40));
      await tester.pumpAndSettle();
      expect(input, findsOneWidget);
      final editable = find.descendant(
        of: input,
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(editable).minLines, 1);
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
      final initial = tester.getSize(input);
      await tester.enterText(editable, '第一行\n第二行\n第三行');
      await tester.pumpAndSettle();
      expect(tester.getSize(input).height, greaterThan(initial.height));
      expect(tester.getSize(input).width, initial.width);
      await tester.enterText(editable, List.filled(12, '多行内容').join('\n'));
      await tester.pumpAndSettle();
      final capped = tester.getSize(input).height;
      await tester.enterText(editable, List.filled(20, '更多内容').join('\n'));
      await tester.pumpAndSettle();
      expect(tester.getSize(input).height, capped);
      await tester.enterText(editable, '一行');
      await tester.pumpAndSettle();
      expect(tester.getSize(input), initial);
      expect(f.posts, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reply keeps drafts silently and keeps publish near the input', (
    tester,
  ) async {
    final f = WriteFixture();
    addTearDown(f.close);
    await mountWriter(tester, f, const Size(412, 892));
    await tester.tap(find.byTooltip('写回复'));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('reply-input'));
    final gap =
        tester
            .getTopLeft(
              find
                  .ancestor(
                    of: find.text('发布回复'),
                    matching: find.byType(FButton),
                  )
                  .first,
            )
            .dy -
        tester.getBottomLeft(input).dy;
    expect(gap, inInclusiveRange(0, 16));
    expect(find.text('草稿自动保存在本机'), findsNothing);
    await tester.enterText(
      find.descendant(of: input, matching: find.byType(EditableText)),
      '保留这份本地回复',
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('关闭编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('写回复'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(const ValueKey('reply-input')),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      '保留这份本地回复',
    );
    expect(find.text('草稿已保存在本机'), findsNothing);
    expect(f.posts, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'short floor body and missing-time author have 48dp reply targets',
    (tester) async {
      final f = WriteFixture()..reply = '短回复';
      addTearDown(f.close);
      await mountWriter(tester, f, const Size(412, 892));
      final body = find
          .ancestor(of: find.text('短回复'), matching: find.byType(InkWell))
          .first;
      final author = find
          .ancestor(of: find.text('虚构作者').last, matching: find.byType(InkWell))
          .first;
      for (final target in [body, author]) {
        expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(target).width, greaterThanOrEqualTo(48));
      }
      // The empty portion of the author target remains actionable.
      await tester.tapAt(tester.getBottomLeft(author) + const Offset(8, -4));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ForumEditor>(find.byType(ForumEditor)).target.pid,
        '202',
      );
      expect(f.posts, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('landscape floor menu exposes copy and author actions', (
    tester,
  ) async {
    final f = WriteFixture()..reply = '横屏楼层正文';
    addTearDown(f.close);
    await mountWriter(tester, f, const Size(914, 411));
    await tester.longPress(find.text('横屏楼层正文'));
    await tester.pumpAndSettle();
    expect(find.text('复制全部').hitTestable(), findsOneWidget);
    expect(find.text('查看作者空间').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'a comment without a user ID never opens the floor author space',
    (tester) async {
      final f = WriteFixture()
        ..postedComment = '未知账号的评论'
        ..commentUid = '';
      addTearDown(f.close);
      await mountWriter(tester, f, const Size(412, 892));
      await tester.longPress(find.text('未知账号的评论'));
      await tester.pumpAndSettle();
      expect(find.text('复制全部'), findsOneWidget);
      expect(find.text('查看作者空间'), findsNothing);
      expect(f.posts, 0);
    },
  );
  testWidgets(
    'floor tap targets inline reply; long press copies; nested reply keeps author',
    (tester) async {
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
      final f = WriteFixture()
        ..reply = '第二楼内容'
        ..postedComment = '楼中评论内容';
      addTearDown(f.close);
      await mountWriter(tester, f, const Size(412, 892));
      expect(find.text('点评'), findsNothing);
      await tester.tap(find.text('第二楼内容'));
      await tester.pumpAndSettle();
      var target = tester.widget<ForumEditor>(find.byType(ForumEditor)).target;
      expect(target.kind, ForumWriteKind.comment);
      expect(target.pid, '202');
      await tester.tap(find.byTooltip('关闭编辑'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('第二楼内容'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制全部'));
      await tester.pumpAndSettle();
      expect(copied, '第二楼内容');
      await tester.tap(find.text('楼中评论内容'));
      await tester.pumpAndSettle();
      target = tester.widget<ForumEditor>(find.byType(ForumEditor)).target;
      expect(target.pid, '201');
      expect(target.replyTo, '虚构点评者');
      expect(f.posts, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'native review acknowledgement closes editor without offering a published floor',
    (tester) async {
      final f = WriteFixture()
        ..moderated = true
        ..moderationText = '回復需要審核，請等待通過 如果您的瀏覽器沒有自動跳轉，請點擊此鏈接';
      addTearDown(f.close);
      await mountWriter(tester, f, const Size(412, 892));
      await tester.tap(find.byTooltip('写回复'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('reply-input')),
          matching: find.byType(EditableText),
        ),
        writeText,
      );
      await tester.tap(find.text('发布回复'));
      await tester.pumpAndSettle();
      expect(f.posts, 1);
      expect(find.byType(ForumEditor), findsNothing);
      expect(find.text('已提交，等待网站审核'), findsOneWidget);
      expect(find.text('查看新回复'), findsNothing);
      expect(find.text(writeText), findsNothing);
      expect(f.store.drafts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    testWidgets(
      'real writer keeps reading position, offers explicit reply navigation and respects disabled append at $size',
      (tester) async {
        final f = WriteFixture();
        addTearDown(f.close);
        await mountWriter(tester, f, size);
        expect(find.text('原始正文'), findsOneWidget);
        await tester.tap(find.byTooltip('写回复'));
        await tester.pumpAndSettle();
        expect(find.byType(ForumEditor), findsOneWidget);
        expect(find.textContaining('发布到网站'), findsOneWidget);
        expect(find.text('添加演示配图'), findsNothing);
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('reply-input')),
            matching: find.byType(EditableText),
          ),
          writeText,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('发布回复'));
        await tester.pumpAndSettle();
        expect(
          f.posts,
          1,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data)
              .join('|'),
        );
        expect(find.byType(ForumEditor), findsNothing);
        expect(find.text(writeText), findsNothing);
        expect(find.text('回复已发布'), findsOneWidget);
        await tester.tap(find.text('查看新回复'));
        await tester.pumpAndSettle();
        expect(find.text(writeText), findsOneWidget);
        await tester.longPress(find.text(writeText));
        await tester.pumpAndSettle();
        f.denied = true;
        await tester.tap(find.text('追评'));
        await tester.pumpAndSettle();
        expect(find.text('网站暂未开放追评'), findsOneWidget);
        expect(find.byType(ForumEditor), findsNothing);
        expect(
          f.posts,
          1,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data)
              .join('|'),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'rejected submission retains text and draft on a narrow large-text device',
    (tester) async {
      final f = WriteFixture()..rejectPost = true;
      addTearDown(f.close);
      await mountWriter(tester, f, const Size(320, 640), scale: 1.6);
      await tester.tap(find.byTooltip('写回复'));
      await tester.pumpAndSettle();
      final input = find.descendant(
        of: find.byKey(const ValueKey('reply-input')),
        matching: find.byType(EditableText),
      );
      await tester.enterText(input, writeText);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('发布回复'));
      await tester.tap(find.text('发布回复'));
      await tester.pumpAndSettle();
      expect(find.textContaining('当前权限不能提交'), findsOneWidget);
      expect(tester.widget<EditableText>(input).controller.text, writeText);
      expect(f.store.drafts.values.any((d) => d.contains(writeText)), true);
      expect(find.text('重新加载提交表单'), findsOneWidget);
      expect(
        f.posts,
        1,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join('|'),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('compact reply keeps input and submit above the keyboard', (
    tester,
  ) async {
    final f = WriteFixture();
    addTearDown(f.close);
    await mountWriter(tester, f, const Size(320, 640), scale: 1.6);
    await tester.tap(find.byTooltip('写回复'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byKey(const ValueKey('reply-input')),
      matching: find.byType(EditableText),
    );
    expect(
      tester.getRect(input).overlaps(const Rect.fromLTWH(0, 0, 320, 380)),
      true,
    );
    expect(tester.getRect(find.text('发布回复')).bottom, lessThanOrEqualTo(380));
    expect(find.text('发布回复').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'landscape IME retains a hittable input line and publish action',
    (tester) async {
      final f = WriteFixture();
      addTearDown(f.close);
      await mountWriter(tester, f, const Size(892, 412), scale: 1.3);
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await tester.tap(find.byTooltip('写回复'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 263);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final input = find.descendant(
        of: find.byKey(const ValueKey('reply-input')),
        matching: find.byType(EditableText),
      );
      expect(input.hitTestable(), findsOneWidget);
      await tester.enterText(input, 'First line\nSecond line\nThird line');
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(input)
            .intersect(const Rect.fromLTWH(0, 0, 892, 149))
            .height,
        greaterThanOrEqualTo(24),
      );
      expect(find.text('发布回复').hitTestable(), findsOneWidget);
      expect(find.byTooltip('关闭编辑').hitTestable(), findsOneWidget);
      final field = tester.getRect(find.byKey(const ValueKey('reply-input')));
      expect(field.top, greaterThanOrEqualTo(24));
      expect(field.bottom, lessThanOrEqualTo(149));
      expect(tester.takeException(), isNull);
    },
  );
}
