import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

enum ContentTagTone { neutral, info, positive, accent }

class ContentTag extends StatelessWidget {
  static const compactTextStyle = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w400,
  );
  static const compactPadding = EdgeInsets.symmetric(
    horizontal: 6,
    vertical: 2,
  );

  const ContentTag({
    super.key,
    required this.label,
    this.onPressed,
    this.compact = false,
    this.selected,
    this.trailingIcon,
    this.tone = ContentTagTone.neutral,
    this.soft = false,
    this.onDeleted,
    this.enabled = true,
    this.reserveDeleteSpace = false,
    this.maxLines,
    this.count,
  }) : assert(onPressed == null || onDeleted == null);

  ContentTag.resource({
    super.key,
    required this.label,
    this.compact = false,
    this.onPressed,
    this.selected,
  }) : tone = switch (label.trim().toUpperCase()) {
         '高清' || 'HD' || '4K' => ContentTagTone.info,
         '字幕' => ContentTagTone.positive,
         '磁力' => ContentTagTone.accent,
         _ => ContentTagTone.neutral,
       },
       soft = true,
       trailingIcon = selected == true && onPressed != null
           ? FLucideIcons.check
           : null,
       onDeleted = null,
       enabled = true,
       reserveDeleteSpace = false,
       maxLines = null,
       count = null;

  final String label;
  final int? count;
  final VoidCallback? onPressed;
  final bool compact;
  final bool? selected;
  final IconData? trailingIcon;
  final ContentTagTone tone;
  final bool soft;
  final VoidCallback? onDeleted;
  final bool enabled;
  final bool reserveDeleteSpace;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = switch (tone) {
      ContentTagTone.info =>
        dark ? const Color(0xffa6caff) : const Color(0xff265ca0),
      ContentTagTone.positive =>
        dark ? const Color(0xff8cdbb2) : const Color(0xff176744),
      ContentTagTone.accent => colors.primary,
      ContentTagTone.neutral =>
        selected == true
            ? colors.primary
            : soft
            ? colors.mutedForeground
            : colors.foreground,
    };
    final deleteSlot = onDeleted != null || reserveDeleteSpace;
    final small = soft && compact && onPressed == null && !deleteSlot;
    final text = Text(
      label,
      textAlign: TextAlign.center,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      softWrap: maxLines != 1,
      style: small
          ? compactTextStyle.copyWith(color: ink)
          : TextStyle(
              fontSize: 13,
              height: 20 / 13,
              fontWeight: FontWeight.w400,
              color: ink,
            ),
    );
    final decoration = BoxDecoration(
      color: soft
          ? Color.alphaBlend(
              ink.withValues(
                alpha: selected == true ? .22 : (dark ? .16 : .09),
              ),
              colors.background,
            )
          : selected == true
          ? Color.lerp(colors.background, ink, .08)
          : null,
      border: soft && selected != true
          ? null
          : Border.all(color: soft ? ink : colors.border),
      borderRadius: BorderRadius.circular(small ? 5 : 6),
    );
    if (deleteSlot) {
      final visualHeight =
          (20 * MediaQuery.textScalerOf(context).scale(13) / 13 + 8).clamp(
            32.0,
            double.infinity,
          );
      return SizedBox(
        height: visualHeight.clamp(48.0, double.infinity),
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: double.infinity,
              height: visualHeight,
              child: DecoratedBox(
                decoration: decoration,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 36),
                  child: Center(child: text),
                ),
              ),
            ),
            if (onDeleted != null)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: IconButton(
                  tooltip: '移除 $label',
                  onPressed: enabled ? onDeleted : null,
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  visualDensity: VisualDensity.standard,
                  icon: Icon(FLucideIcons.x, size: 16, color: ink),
                ),
              ),
          ],
        ),
      );
    }
    final tag = Container(
      constraints: small
          ? null
          : const BoxConstraints(minWidth: 48, minHeight: 28),
      padding: small
          ? compactPadding
          : const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: decoration,
      child: count != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: text),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    color: selected == true ? ink : colors.mutedForeground,
                  ),
                ),
                if (trailingIcon != null) ...[
                  const SizedBox(width: 6),
                  Icon(trailingIcon, size: 12, color: colors.mutedForeground),
                ],
              ],
            )
          : trailingIcon == null
          ? text
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: text),
                const SizedBox(width: 6),
                Icon(trailingIcon, size: 12, color: colors.mutedForeground),
              ],
            ),
    );
    if (onPressed == null) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: compact || soft ? 0 : 10),
        child: tag,
      );
    }
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: enabled ? onPressed : null,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(vertical: 10),
          visualDensity: VisualDensity.standard,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        child: tag,
      ),
    );
  }
}
