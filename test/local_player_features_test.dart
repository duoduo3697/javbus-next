import 'dart:async';

// Official controls use the legacy Material surface.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jnext/features/local_media/local_playback_session.dart';
import 'package:jnext/features/local_media/local_player_controls.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';

import 'local_playback_session_test.dart' show SessionPlatform, SessionPlayer;
import 'local_player_gestures_test.dart' show GestureVideoController;
import 'local_media_test.dart' show video, other;
import 'support.dart' show MemoryStore;

void main() {
  for (final size in [
    const Size(360, 640),
    const Size(800, 320),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets('player features fit $size and lock blocks gestures', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final platform = SessionPlatform();
      final backend = SessionPlayer();
      final session = LocalPlaybackSession(
        LocalMediaRepository(MemoryStore(), platform),
        platform,
        createPlayer: () => Player(platformPlayer: backend),
        createController: GestureVideoController.new,
        connectAudio: (s) async => LocalAudioHandler(s),
      );
      final starting = session.start(video, [video, other]);
      await tester.pump();
      await starting;
      var shots = 0, brightness = 0;
      final saving = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Video(
              controller: session.controller!,
              wakelock: false,
              controls: (state) => LocalPlayerControls(
                video: state,
                player: session.player!,
                name: video.name,
                initialBrightness: .5,
                readVolume: () async => .5,
                writeVolume: (v) async => v,
                onBrightness: (_) => brightness++,
                onBrightnessReset: () {},
                onExternalSubtitle: () async {},
                onError: () => fail('unexpected operation error'),
                session: session,
                onScreenshot: () {
                  shots++;
                  return saving.future;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byTooltip('快退 10 秒'), findsNothing);
      expect(find.byTooltip('快进 10 秒'), findsNothing);
      final previous = tester.getRect(find.byTooltip('上一集'));
      final play = tester.getRect(find.byTooltip('播放或暂停'));
      final next = tester.getRect(find.byTooltip('下一集'));
      expect(previous.left, lessThanOrEqualTo(24));
      expect(previous.bottom, greaterThan(size.height - 80));
      expect(previous.right, lessThanOrEqualTo(play.left));
      expect(play.right, lessThanOrEqualTo(next.left));
      expect(previous.center.dy, play.center.dy);
      expect(play.center.dy, next.center.dy);
      for (final rect in [previous, play, next]) {
        expect(rect.width, greaterThanOrEqualTo(48));
        expect(rect.height, greaterThanOrEqualTo(48));
      }
      await tester.tap(find.byTooltip('下一集'));
      await tester.pumpAndSettle();
      expect(session.current!.id, other.id);
      await tester.tap(find.byTooltip('上一集'));
      await tester.pumpAndSettle();
      expect(session.current!.id, video.id);
      final toggles = backend.toggles;
      await tester.tap(find.byTooltip('播放或暂停'));
      await tester.pumpAndSettle();
      expect(backend.toggles, toggles + 1);
      await tester.tap(find.byTooltip('顺序播放'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('列表循环'));
      await tester.pumpAndSettle();
      expect(session.repeat, LocalRepeatMode.loop);
      await tester.tap(find.byTooltip('播放列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(other.name));
      await tester.pumpAndSettle();
      expect(session.current!.id, other.id);
      await tester.tap(find.byTooltip('开启后台播放'));
      await tester.pumpAndSettle();
      expect(session.background, isTrue);
      if (find.byTooltip('锁定操作').hitTestable().evaluate().isEmpty) {
        await tester.tapAt(Offset(size.width / 2, size.height / 2));
        await tester.pump(const Duration(milliseconds: 350));
      }
      await tester.tap(find.byTooltip('锁定操作'));
      await tester.pumpAndSettle();
      expect(session.locked, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(session.locked, isTrue);
      expect(find.byTooltip('解锁操作'), findsOneWidget);
      final volume = backend.state.volume;
      final seeks = backend.seeks.length;
      await tester.dragFrom(
        Offset(size.width * .2, size.height * .4),
        const Offset(0, -50),
      );
      await tester.dragFrom(
        Offset(size.width * .8, size.height * .4),
        const Offset(0, 50),
      );
      await tester.tapAt(Offset(size.width * .7, size.height - 96));
      await tester.pump();
      expect(brightness, 0);
      expect(backend.state.volume, volume);
      expect(backend.seeks.length, seeks);
      await tester.tap(find.byTooltip('解锁操作'));
      await tester.pumpAndSettle();
      expect(session.locked, isFalse);
      if (find.byTooltip('截取当前画面').hitTestable().evaluate().isEmpty) {
        await tester.tapAt(Offset(size.width / 2, size.height / 2));
        await tester.pump(const Duration(milliseconds: 350));
      }
      await tester.tap(find.byTooltip('截取当前画面'));
      await tester.pump();
      expect(shots, 1);
      expect(find.byTooltip('正在截图'), findsOneWidget);
      saving.complete();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(session.stop);
      session.dispose();
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });
  }
}
