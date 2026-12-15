import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'app_feedback.dart';

Future<void> copyText(BuildContext context, String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      showAppFeedback(
        context,
        '已复制',
        icon: FLucideIcons.check,
        keyName: 'copy-feedback',
        duration: const Duration(milliseconds: 1400),
      );
    }
  } catch (_) {
    if (context.mounted) showAppFeedback(context, '复制失败，请重试');
  }
}
