import 'dart:ui';

// Official media_kit controls use legacy Material; keep this surface local.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../../app/theme.dart';

typedef PlayerSettingChoice = ({
  String label,
  bool selected,
  VoidCallback onTap,
});

/// Lives in the video's own Stack so the playing frame stays behind the glass.
class PlayerSettingsOverlay extends StatelessWidget {
  const PlayerSettingsOverlay({
    super.key,
    required this.title,
    required this.choices,
    required this.onClose,
    this.compact = false,
  });

  final String title;
  final List<PlayerSettingChoice> choices;
  final VoidCallback onClose;
  final bool compact;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) onClose();
    },
    child: Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onClose,
            child: Semantics(
              label: '关闭播放菜单',
              button: true,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) => Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: compact ? 520 : 400,
                    maxHeight: (bounds.maxHeight - 96).clamp(96, 520),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Material(
                        color: Colors.black.withValues(alpha: .64),
                        shape: RoundedRectangleBorder(
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: .16),
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 16,
                                right: 4,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '关闭$title',
                                    color: Colors.white,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 48,
                                      height: 48,
                                    ),
                                    onPressed: onClose,
                                    icon: const Icon(FLucideIcons.x, size: 20),
                                  ),
                                ],
                              ),
                            ),
                            Flexible(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                child: compact
                                    ? Wrap(
                                        spacing: 4,
                                        runSpacing: 4,
                                        children: [
                                          for (final choice in choices)
                                            _choice(choice, compact: true),
                                        ],
                                      )
                                    : Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          for (final choice in choices)
                                            _choice(choice),
                                        ],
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
        ),
      ],
    ),
  );

  Widget _choice(PlayerSettingChoice choice, {bool compact = false}) {
    final accent = AppTheme.dark.colors.primary;
    return Semantics(
      button: true,
      selected: choice.selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          color: choice.selected
              ? accent.withValues(alpha: .18)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: choice.onTap,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 64, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: compact
                    ? Text(
                        choice.label,
                        style: TextStyle(
                          color: choice.selected ? accent : Colors.white,
                          fontSize: 14,
                          fontWeight: choice.selected ? FontWeight.w600 : null,
                          decoration: choice.selected
                              ? TextDecoration.underline
                              : TextDecoration.none,
                        ),
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: Text(
                              choice.label,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 20,
                            child: choice.selected
                                ? Icon(
                                    FLucideIcons.check,
                                    color: accent,
                                    size: 20,
                                  )
                                : null,
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
