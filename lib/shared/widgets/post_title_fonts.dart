import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/platform_actions.dart';

const missingSystemEmojiFonts = ['PingFang SC', 'JNextEmoji'];

final postTitleFontsProvider = FutureProvider<List<String>?>((ref) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
  final available = await ref.read(platformActionsProvider).hasColorEmojiFont();
  return ['PingFang SC', if (available) 'Apple Color Emoji', 'JNextEmoji'];
});

List<String>? pendingPostTitleFonts() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
    ? missingSystemEmojiFonts
    : null;
