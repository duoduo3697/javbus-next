import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

Color panelBarrierColor(BuildContext context) => const Color(0xff16151a)
    .withValues(
      alpha: Theme.of(context).brightness == Brightness.dark ? .64 : .38,
    );

/// The route owns the keyboard inset. Each body keeps its own scrolling,
/// bottom safe area and (for editors) back handling.
Future<T?> showAppPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double maxWidth = 560,
  bool dismissible = true,
}) => showModalBottomSheet<T>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  isScrollControlled: true,
  isDismissible: dismissible,
  enableDrag: dismissible,
  showDragHandle: false,
  constraints: BoxConstraints(maxWidth: maxWidth),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  clipBehavior: Clip.antiAlias,
  barrierColor: panelBarrierColor(context),
  backgroundColor: Colors.transparent,
  elevation: 0,
  builder: (sheet) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
    child: Material(color: sheet.theme.colors.card, child: builder(sheet)),
  ),
);

class AppPanelHeader extends StatelessWidget {
  const AppPanelHeader({
    super.key,
    required this.title,
    required this.onClose,
    this.closeLabel = '关闭',
    this.maxLines = 1,
  });

  final String title, closeLabel;
  final VoidCallback? onClose;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final route = ModalRoute.of(context);
    final draggable = route is ModalBottomSheetRoute && route.enableDrag;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (draggable)
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 2),
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colors.mutedForeground.withValues(alpha: .36),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          )
        else
          const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: 18,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              SizedBox.square(
                dimension: 48,
                child: IconButton(
                  tooltip: closeLabel,
                  onPressed: onClose,
                  icon: Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.muted,
                    ),
                    child: const Icon(FLucideIcons.x, size: 18),
                  ),
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: colors.border),
      ],
    );
  }
}

class AppPanelFooter extends StatelessWidget {
  const AppPanelFooter({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 20, 16),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.theme.colors.border)),
    ),
    padding: padding,
    child: child,
  );
}
