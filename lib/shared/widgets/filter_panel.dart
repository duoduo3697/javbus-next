import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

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
      builder: (context) => Dialog(
        backgroundColor: context.theme.colors.background,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: simple ? 420 : 900),
          child: builder(context),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    constraints: const BoxConstraints(maxWidth: 560),
    backgroundColor: context.theme.colors.background,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: LayoutBuilder(
        builder: (context, bounds) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The built-in handle always reserves 48 dp, even when the
            // landscape keyboard leaves room only for the field and actions.
            if (bounds.maxHeight >= 3 * kMinInteractiveDimension + 16)
              Semantics(
                button: true,
                label: MaterialLocalizations.of(context)
                    .modalBarrierDismissLabel,
                onTap: () => Navigator.maybePop(context),
                child: SizedBox.square(
                  dimension: kMinInteractiveDimension,
                  child: Center(
                    child: Container(
                      width: 32,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            Flexible(child: builder(context)),
          ],
        ),
      ),
    ),
  );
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
      spacing: 20,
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
              padding: EdgeInsets.fromLTRB(
                20,
                compact ? 0 : 4,
                20,
                compact ? 0 : 16,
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
                  Padding(
                    padding: const EdgeInsets.only(left: 20, right: 8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 56),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.title,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '关闭筛选',
                            onPressed: widget.busy
                                ? null
                                : () => Navigator.pop(context),
                            icon: const Icon(FLucideIcons.x, size: 20),
                          ),
                        ],
                      ),
                    ),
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
                  Container(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: context.theme.colors.border),
                      ),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      20,
                      compact ? 0 : 12,
                      20,
                      compact ? 0 : 16,
                    ),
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
