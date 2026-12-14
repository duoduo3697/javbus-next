// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jnext/features/local_media/local_player_controls.dart';

class GesturePlayer extends PlatformPlayer {
  GesturePlayer() : super(configuration: const PlayerConfiguration()) {
    state = state.copyWith(
      duration: const Duration(minutes: 10),
      position: const Duration(minutes: 5),
      volume: 50,
      rate: 1.25,
    );
  }
  int toggles = 0;
  @override
  Future<void> playOrPause() async {
    toggles++;
    state = state.copyWith(playing: !state.playing);
    playingController.add(state.playing);
  }

  final seeks = <Duration>[];
  @override
  Future<void> seek(Duration value) async {
    seeks.add(value);
    state = state.copyWith(position: value);
    positionController.add(value);
  }

  @override
  Future<void> setVolume(double value) async {
    state = state.copyWith(volume: value);
    volumeController.add(value);
  }

  @override
  Future<void> setRate(double value) async {
    state = state.copyWith(rate: value);
    rateController.add(value);
  }
}

// Keep the real Video/controls tree without initializing a native decoder.
class GestureVideoController implements VideoController {
  GestureVideoController(this.player);
  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final size in [const Size(400, 800), const Size(900, 500)]) {
    for (final fullscreen in [false, true]) {
      testWidgets(
        'video gestures and seek hit bounds at $size fullscreen=$fullscreen',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final backend = GesturePlayer();
          final player = Player(platformPlayer: backend);
          var brightness = .5, systemVolume = .5;
          await tester.pumpWidget(
            MaterialApp(
              home: Video(
                controller: GestureVideoController(player),
                wakelock: false,
                controls: (video) {
                  final controls = LocalPlayerControls(
                    video: video,
                    player: player,
                    name: 'sample.mp4',
                    initialBrightness: .5,
                    readVolume: () async => systemVolume,
                    writeVolume: (v) async => systemVolume = v,
                    onBrightness: (v) => brightness = v,
                    onBrightnessReset: () {},
                    onExternalSubtitle: () async {},
                    onError: () => fail('unexpected playback error'),
                  );
                  return fullscreen
                      ? FullscreenInheritedWidget(
                          parent: video,
                          child: controls,
                        )
                      : controls;
                },
              ),
            ),
          );
          await tester.pump();
          final left = Offset(size.width * .2, size.height * .45);
          final right = Offset(size.width * .8, size.height * .45);
          await tester.dragFrom(left, const Offset(0, -40));
          expect(brightness, greaterThan(.5));
          await tester.dragFrom(right, const Offset(0, -40));
          await tester.pump();
          expect(systemVolume, greaterThan(.5));
          systemVolume = .2; // A hardware-button change between gestures.
          await tester.dragFrom(right, const Offset(0, -30));
          await tester.pump();
          expect(systemVolume, inExclusiveRange(.2, .6));
          expect(backend.state.volume, 50);
          final hold = await tester.startGesture(left);
          await tester.pump(const Duration(milliseconds: 600));
          expect(backend.state.rate, 2);
          await hold.up();
          await tester.pump();
          expect(backend.state.rate, 1.25);
          final forward = await tester.startGesture(left);
          await forward.moveBy(const Offset(30, 0));
          await forward.moveBy(const Offset(30, 0));
          await forward.moveBy(const Offset(40, 0));
          await forward.up();
          expect(backend.seeks.last, greaterThan(const Duration(minutes: 5)));
          final advanced = backend.state.position;
          final backward = await tester.startGesture(right);
          await backward.moveBy(const Offset(-30, 0));
          await backward.moveBy(const Offset(-30, 0));
          await backward.moveBy(const Offset(-40, 0));
          await backward.up();
          expect(backend.seeks.last, lessThan(advanced));
          // The seek line stays above the responsive toolbar; both sides must seek.
          final seekBottom = size.width < 560 ? 144 : 96;
          for (final dy in [-15.0, 0.0, 15.0]) {
            final count = backend.seeks.length;
            await tester.tapAt(
              Offset(size.width * .3, size.height - seekBottom + dy),
            );
            await tester.pump();
            expect(backend.seeks.length, greaterThan(count));
            expect(backend.seeks.last.inSeconds, closeTo(180, 12));
          }
          // Hidden controls must retain the same video gestures.
          await tester.pump(const Duration(seconds: 4));
          final lower = brightness;
          await tester.dragFrom(left, const Offset(0, 30));
          expect(brightness, lessThan(lower));
          for (final x in [.2, .5, .8]) {
            final point = Offset(size.width * x, size.height * .3);
            final count = backend.toggles;
            final seeks = backend.seeks.length;
            final playing = backend.state.playing;
            final start = Duration(seconds: 10 + count);
            final firstTap = await tester.createGesture();
            await firstTap.down(point, timeStamp: start);
            await tester.pump();
            expect(
              find.byTooltip(fullscreen ? '退出全屏' : '返回').first.hitTestable(),
              findsNothing,
            );
            await firstTap.up(
              timeStamp: start + const Duration(milliseconds: 20),
            );
            await tester.pump(const Duration(milliseconds: 80));
            expect(
              find.byTooltip(fullscreen ? '退出全屏' : '返回').first.hitTestable(),
              findsNothing,
            );
            final secondTap = await tester.createGesture();
            await secondTap.down(
              point,
              timeStamp: start + const Duration(milliseconds: 100),
            );
            await secondTap.up(
              timeStamp: start + const Duration(milliseconds: 120),
            );
            await tester.pump(const Duration(milliseconds: 250));
            expect(
              find.byTooltip(fullscreen ? '退出全屏' : '返回').first.hitTestable(),
              findsNothing,
            );
            expect(backend.toggles, count + 1);
            expect(backend.state.playing, !playing);
            expect(backend.seeks.length, seeks);
          }
          await tester.tapAt(Offset(size.width * .2, size.height * .3));
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            find.byTooltip(fullscreen ? '退出全屏' : '返回').first.hitTestable(),
            findsNothing,
          );
          await tester.pump(const Duration(milliseconds: 250));
          expect(
            find.byTooltip(fullscreen ? '退出全屏' : '返回').first.hitTestable(),
            findsOneWidget,
          );
          final visibleCount = backend.toggles;
          final tapPoint = Offset(size.width * .2, size.height * .3);
          await tester.tapAt(tapPoint);
          await tester.pump(const Duration(milliseconds: 80));
          expect(
            find.byTooltip(fullscreen ? '退出全屏' : '返回').first.hitTestable(),
            findsOneWidget,
          );
          await tester.tapAt(tapPoint);
          await tester.pump(const Duration(milliseconds: 250));
          expect(
            find.byTooltip(fullscreen ? '退出全屏' : '返回').first.hitTestable(),
            findsOneWidget,
          );
          expect(backend.toggles, visibleCount + 1);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 4));
          await backend.dispose();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
