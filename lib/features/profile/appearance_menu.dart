import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';

Future<void> showAppearanceMenu(BuildContext context) => showAppMenu<void>(
  context,
  label: '外观',
  anchor: context,
  builder: (_) => const AppearanceMenu(),
);

class AppearanceMenu extends ConsumerStatefulWidget {
  const AppearanceMenu({super.key, this.onBack});
  final VoidCallback? onBack;

  @override
  ConsumerState<AppearanceMenu> createState() => _AppearanceMenuState();
}

class _AppearanceMenuState extends ConsumerState<AppearanceMenu> {
  bool saving = false;
  String? error;

  Future<void> select(String value) async {
    if (value == 'back') {
      widget.onBack?.call();
      return;
    }
    final mode = ThemeMode.values.byName(value);
    if (mode == ref.read(themeProvider)) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await ref.read(themeProvider.notifier).select(mode);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          error = '外观设置未保存，请重试';
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(themeProvider);
    return AppMenuList<String>(
      error: error,
      onSelected: select,
      items: [
        if (widget.onBack != null)
          AppMenuItem(
            value: 'back',
            label: '返回上一级',
            icon: FLucideIcons.arrowLeft,
            enabled: !saving,
          ),
        for (final (mode, label, icon) in [
          (ThemeMode.system, '跟随系统', FLucideIcons.monitor),
          (ThemeMode.light, '浅色', FLucideIcons.sun),
          (ThemeMode.dark, '深色', FLucideIcons.moon),
        ])
          AppMenuItem(
            value: mode.name,
            label: label,
            icon: icon,
            selected: selected == mode,
            enabled: !saving,
            trailing: selected == mode ? FLucideIcons.check : null,
            dividerBefore: widget.onBack != null && mode == ThemeMode.system,
          ),
      ],
      footer: saving ? '正在保存…' : null,
    );
  }
}
