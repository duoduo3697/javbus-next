import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'app_feedback.dart';

Future<void> copyText(BuildContext context, String text) async {
  final feedback = AppFeedbackTarget(context);
  try {
    await Clipboard.setData(ClipboardData(text: text));
    feedback.show(
      '已复制',
      kind: AppFeedbackKind.success,
      icon: FLucideIcons.check,
      keyName: 'copy-feedback',
    );
  } catch (_) {
    feedback.show('复制失败，请重试');
  }
}
