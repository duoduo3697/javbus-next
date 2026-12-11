// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/local_media/player_settings_overlay.dart';

void main() {
  for (final size in [
    const Size(360, 640),
    const Size(800, 320),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final compact in [false, true]) {
      testWidgets('video menu fits $size compact=$compact at large font', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        var selected = -1;
        var closed = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Stack(
              children: [
                const ColoredBox(color: Colors.blue),
                PlayerSettingsOverlay(
                  title: compact ? '播放倍速' : '字幕',
                  compact: compact,
                  choices: [
                    for (var i = 0; i < 12; i++)
                      (
                        label: compact
                            ? '${(i + 1) * .25}×'
                            : '轨道 $i · 很长的字幕语言与文件名称测试.ass',
                        selected: i == 2,
                        onTap: () => selected = i,
                      ),
                  ],
                  onClose: () => closed = true,
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        final last = find.text(compact ? '3.0×' : '轨道 11 · 很长的字幕语言与文件名称测试.ass');
        await tester.ensureVisible(last);
        await tester.tap(last);
        expect(selected, 11);
        expect(find.byType(BackdropFilter), findsOneWidget);
        expect(find.byType(ColoredBox), findsWidgets);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(closed, isTrue);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('outside tap dismisses only the video menu', (tester) async {
    var closed = false;
    var underlyingTap = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            GestureDetector(onTap: () => underlyingTap = true),
            PlayerSettingsOverlay(
              title: '音轨',
              choices: [(label: '自动选择', selected: true, onTap: () {})],
              onClose: () => closed = true,
            ),
          ],
        ),
      ),
    );
    await tester.tapAt(const Offset(20, 20));
    expect(closed, isTrue);
    expect(underlyingTap, isFalse);
  });
}
