import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/widgets/post_title_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.jnext/actions');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var calls = 0;
  Object? response;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    calls = 0;
    response = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'hasColorEmojiFont');
      calls++;
      if (response is Exception) throw response!;
      return response;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'loaded iOS color font precedes bundled fallback and is checked once',
    () async {
      response = true;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(pendingPostTitleFonts(), missingSystemEmojiFonts);
      expect(await container.read(postTitleFontsProvider.future), [
        'PingFang SC',
        'Apple Color Emoji',
        'JNextEmoji',
      ]);
      await container.read(postTitleFontsProvider.future);
      expect(calls, 1);
    },
  );

  for (final value in [
    false,
    null,
    MissingPluginException(),
    PlatformException(code: 'unavailable'),
  ]) {
    test(
      'unavailable iOS font falls back safely for ${value.runtimeType}',
      () async {
        response = value;
        final container = ProviderContainer();
        addTearDown(container.dispose);
        expect(
          await container.read(postTitleFontsProvider.future),
          missingSystemEmojiFonts,
        );
      },
    );
  }

  test('Android keeps native font fallback without invoking iOS API', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(pendingPostTitleFonts(), isNull);
    expect(await container.read(postTitleFontsProvider.future), isNull);
    expect(calls, 0);
  });
}
