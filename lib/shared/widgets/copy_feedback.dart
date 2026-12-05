import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

VoidCallback? _dismissCopyFeedback;

Future<void> copyText(BuildContext context, String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    final colors = context.theme.colors;
    _dismissCopyFeedback?.call();
    late OverlayEntry entry;
    var dismissed = false;
    void dismiss() {
      if (dismissed) return;
      dismissed = true;
      entry.remove();
      entry.dispose();
      if (_dismissCopyFeedback == dismiss) _dismissCopyFeedback = null;
    }

    entry = OverlayEntry(
      builder: (context) {
        final media = MediaQuery.of(context);
        return Positioned(
          left: 16,
          right: 16,
          bottom: media.viewInsets.bottom + media.padding.bottom + 80,
          child: IgnorePointer(
            child: Center(
              child: _CopyNotice(
                dismiss: dismiss,
                child: Semantics(
                  liveRegion: true,
                  child: Material(
                    key: const ValueKey('copy-feedback'),
                    color: colors.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: colors.border),
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.min(
                          media.size.width - 32,
                          128 * media.textScaler.scale(13) / 13,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              FLucideIcons.check,
                              size: 16,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                '已复制',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: colors.foreground,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    _dismissCopyFeedback = dismiss;
    Overlay.of(context, rootOverlay: true).insert(entry);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('复制失败，请重试')));
    }
  }
}

class _CopyNotice extends StatefulWidget {
  const _CopyNotice({required this.dismiss, required this.child});
  final VoidCallback dismiss;
  final Widget child;
  @override
  State<_CopyNotice> createState() => _CopyNoticeState();
}

class _CopyNoticeState extends State<_CopyNotice> {
  late final timer = Timer(const Duration(milliseconds: 1400), widget.dismiss);
  @override
  void initState() {
    super.initState();
    timer;
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
