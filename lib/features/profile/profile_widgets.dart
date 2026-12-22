import '../../shared/widgets/app_feedback.dart';
export '../../shared/widgets/app_feedback.dart'
    show AppFeedbackKind, AppFeedbackTarget;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/content_widgets.dart';
import 'profile_repository.dart';
import 'settings_components.dart';

void inform(
  BuildContext context,
  String text, {
  AppFeedbackKind kind = AppFeedbackKind.error,
}) => showAppFeedback(context, text, kind: kind);
Future<bool> confirm(
  BuildContext context,
  String title,
  String text, {
  String? action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              action ?? title.replaceAll('？', '').replaceAll('?', ''),
            ),
          ),
        ],
      ),
    ) ??
    false;

class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.bottom,
    this.maxWidth = 960,
    this.leading,
    this.showTitle = true,
  });
  final String title;
  final bool showTitle;
  final Widget child;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;
  final double maxWidth;
  final Widget? leading;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: SettingsDetailScope.hidesHeader(context)
        ? (bottom == null && actions.isEmpty
              ? null
              : AppBar(
                  automaticallyImplyLeading: false,
                  toolbarHeight: actions.isEmpty ? 0 : 56,
                  actions: actions,
                  bottom: bottom,
                ))
        : MediaQuery.sizeOf(context).shortestSide >= 600 &&
              context
                      .dependOnInheritedWidgetOfExactType<
                        SettingsDetailScope
                      >() !=
                  null
        ? AppBar(
            automaticallyImplyLeading: false,
            titleSpacing: 0,
            title: SettingsToolbar(
              title: showTitle
                  ? Text(title)
                  : Semantics(
                      namesRoute: true,
                      label: title,
                      child: const SizedBox.shrink(),
                    ),
              leading:
                  leading ??
                  (SettingsDetailScope.backAction(context) != null ||
                          Navigator.of(context).canPop()
                      ? BackButton(
                          onPressed: SettingsDetailScope.backAction(context),
                        )
                      : null),
              actions: actions,
            ),
            bottom: bottom,
          )
        : AppBar(
            title: showTitle
                ? Text(title)
                : Semantics(
                    namesRoute: true,
                    label: title,
                    child: const SizedBox.shrink(),
                  ),
            leading:
                leading ??
                (SettingsDetailScope.backAction(context) == null
                    ? null
                    : BackButton(
                        onPressed: SettingsDetailScope.backAction(context),
                      )),
            actions: actions,
            bottom: bottom,
          ),
    body: SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      ),
    ),
  );
}

PreferredSizeWidget centerTabs(List<String> labels) => PreferredSize(
  preferredSize: const Size.fromHeight(48),
  child: TabBar(
    isScrollable: true,
    tabAlignment: TabAlignment.center,
    tabs: [for (final title in labels) Tab(text: title)],
  ),
);

class AsyncButton extends StatefulWidget {
  const AsyncButton({
    super.key,
    required this.label,
    required this.action,
    this.outline = false,
  });
  final String label;
  final Future<void> Function() action;
  final bool outline;
  @override
  State<AsyncButton> createState() => _AsyncButtonState();
}

class _AsyncButtonState extends State<AsyncButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) => FButton(
    variant: widget.outline ? FButtonVariant.outline : FButtonVariant.primary,
    onPress: busy
        ? null
        : () async {
            setState(() => busy = true);
            try {
              await widget.action();
            } catch (_) {
              if (context.mounted) inform(context, '操作未完成，请重试；原有内容仍保留');
            } finally {
              if (mounted) setState(() => busy = false);
            }
          },
    child: Text(busy ? '处理中…' : widget.label),
  );
}

class AccountRequired extends ConsumerWidget {
  const AccountRequired({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(profileProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: StatusView(
            message: '无法读取账号',
            action: '重试',
            onAction: () => ref.invalidate(profileProvider),
          ),
        ),
        data: (s) => s.signedIn
            ? child
            : LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: StatusView(
                        message: '登录后查看',
                        action: '登录',
                        onAction: () => context.push('/me/login'),
                      ),
                    ),
                  ),
                ),
              ),
      );
}

class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.name, this.size = 48});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) => Align(
    widthFactor: 1,
    heightFactor: 1,
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.theme.colors.primary,
        shape: BoxShape.circle,
      ),
      child: Text(
        name.isEmpty ? 'J' : String.fromCharCode(name.runes.first),
        style: TextStyle(
          fontSize: size * .43,
          fontWeight: FontWeight.w600,
          color: context.theme.colors.primaryForeground,
        ),
      ),
    ),
  );
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: context.theme.colors.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: context.theme.colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(height: 1.6)),
      ],
    ),
  );
}
