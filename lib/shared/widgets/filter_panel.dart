import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'app_panel.dart';
import 'content_tag.dart';

/// Dialog consumes the keyboard insets itself. Only the sheet needs padding.
Future<T?> showFilterPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool simple = false,
}) {
  if (MediaQuery.sizeOf(context).shortestSide >= 600) {
    return showDialog<T>(
      context: context,
      barrierColor: panelBarrierColor(context),
      builder: (context) => Dialog(
        backgroundColor: context.theme.colors.card,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: simple ? 420 : 900),
          child: builder(context),
        ),
      ),
    );
  }
  return showAppPanel<T>(context, builder: builder);
}

Future<T?> chooseFilterOption<T>(
  BuildContext context, {
  required String title,
  required T value,
  required List<(T, String)> options,
}) => showFilterPanel<T>(
  context,
  simple: true,
  builder: (context) => FilterPanel.immediate(
    title: title,
    choices: FilterChoices(
      value: value,
      options: options,
      onChanged: (choice) => Navigator.pop(context, choice),
    ),
  ),
);

class FilterChoices<T> extends StatelessWidget {
  const FilterChoices({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T>? onChanged;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final (key, label) in options)
        ContentTag(
          label: label,
          selected: value == key,
          onPressed: onChanged == null ? null : () => onChanged!(key),
        ),
    ],
  );
}

class FilterGroup extends StatelessWidget {
  const FilterGroup({
    super.key,
    this.title,
    required this.child,
    this.fullWidth = false,
    this.id,
  });
  final String? title;
  final Widget child;
  final bool fullWidth;
  final Object? id;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            title!,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      child,
    ],
  );
}

/// Keep the actual field, including its decoration, visible as the dialog's
/// animated padding changes. A focus event alone precedes the IME resize.
class FilterSearch extends StatefulWidget {
  const FilterSearch({
    super.key,
    required this.onChanged,
    this.controller,
    this.hint = '搜索分类',
  });
  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String> onChanged;
  @override
  State<FilterSearch> createState() => _FilterSearchState();
}

class _FilterSearchState extends State<FilterSearch> {
  final focus = FocusNode();

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    focusNode: focus,
    decoration: InputDecoration(
      hintText: widget.hint,
      prefixIcon: const Icon(FLucideIcons.search, size: 18),
    ),
    onChanged: widget.onChanged,
  );
}

class FilterPanel extends StatefulWidget {
  const FilterPanel({
    super.key,
    required this.groups,
    required this.onReset,
    required this.onApply,
    this.initialGroup,
    this.title = '筛选',
    this.onRefresh,
    this.busy = false,
  }) : immediate = false;

  FilterPanel.immediate({
    super.key,
    required this.title,
    required Widget choices,
  }) : groups = [FilterGroup(child: choices)],
       initialGroup = null,
       onReset = null,
       onApply = null,
       onRefresh = null,
       busy = false,
       immediate = true;

  final String title;
  final List<FilterGroup> groups;
  final Object? initialGroup;
  final VoidCallback? onReset, onApply;
  final bool busy, immediate;
  final Future<void> Function()? onRefresh;
  @override
  State<FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends State<FilterPanel> {
  final anchor = GlobalKey();
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    if (widget.initialGroup != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = anchor.currentContext;
        if (target != null) Scrollable.ensureVisible(target);
      });
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  bool onMetrics(ScrollMetricsNotification event) {
    if (event.depth != 0) return false;
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<_FilterSearchState>();
    if (field == null || !field.focus.hasFocus || !scroll.hasClients) {
      return false;
    }
    final target = field.context.findRenderObject();
    if (target != null &&
        Scrollable.maybeOf(field.context)?.position == scroll.position) {
      scroll.position.ensureVisible(target, alignment: .15);
    }
    return false;
  }

  Widget groups(BuildContext context, BoxConstraints bounds) {
    final wide =
        bounds.maxWidth >= 640 &&
        MediaQuery.textScalerOf(context).scale(14) <= 19;
    Widget section(FilterGroup g) => KeyedSubtree(
      key:
          widget.initialGroup != null &&
              (g.id ?? g.title) == widget.initialGroup
          ? anchor
          : ValueKey(g.id ?? g.title),
      child: g,
    );
    final short = widget.groups.where((g) => !g.fullWidth).toList();
    final pair = wide && short.length > 1;
    final rows = <Widget>[
      if (pair)
        Wrap(
          spacing: 32,
          runSpacing: 20,
          children: [
            for (final g in short)
              SizedBox(width: (bounds.maxWidth - 32) / 2, child: section(g)),
          ],
        ),
      for (final g in widget.groups)
        if (!pair || g.fullWidth) section(g),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: rows,
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 820),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final compact = bounds.maxHeight < 180;
          final body = NotificationListener<ScrollMetricsNotification>(
            onNotification: onMetrics,
            child: SingleChildScrollView(
              controller: scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: widget.onRefresh == null
                  ? null
                  : const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.symmetric(
                horizontal: 20,
                vertical: compact ? 0 : 16,
              ),
              child: LayoutBuilder(builder: groups),
            ),
          );
          return PopScope(
            canPop: !widget.busy,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!compact)
                  AppPanelHeader(
                    title: widget.title,
                    closeLabel: '关闭筛选',
                    onClose: widget.busy ? null : () => Navigator.pop(context),
                  ),
                Flexible(
                  child: widget.onRefresh == null
                      ? body
                      : RefreshIndicator(
                          onRefresh: widget.onRefresh!,
                          child: body,
                        ),
                ),
                if (!widget.immediate)
                  AppPanelFooter(
                    padding: compact
                        ? const EdgeInsets.symmetric(horizontal: 20)
                        : const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: TextButton(
                            onPressed: widget.busy ? null : widget.onReset,
                            child: const Text('重置'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          flex: 2,
                          child: SizedBox(
                            width: 160,
                            child: FButton(
                              onPress: widget.busy ? null : widget.onApply,
                              child: Text(widget.busy ? '应用中…' : '应用'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
