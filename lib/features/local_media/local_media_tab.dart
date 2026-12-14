import 'dart:async';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/app_menu.dart';

enum LocalFilmScope { matched, regular, fc2, anime, pending }

const _labels = {
  LocalFilmScope.matched: '已匹配',
  LocalFilmScope.regular: '有码',
  LocalFilmScope.fc2: 'FC2',
  LocalFilmScope.anime: '动漫',
  LocalFilmScope.pending: '未匹配',
};

/// Keeps the user's choice across tab changes and hides expanded categories
/// while the supplemental session is unavailable.
class LocalFilmFilter extends ChangeNotifier {
  LocalFilmFilter(
    this.tabs, {
    required this.index,
    this.preferences,
    this.expanded,
  }) : _last = tabs.index {
    final saved = preferences?.getString('localFilms.scope');
    _scope =
        LocalFilmScope.values.where((e) => e.name == saved).firstOrNull ??
        LocalFilmScope.regular;
    tabs.addListener(_changed);
  }
  final TabController tabs;
  final int index;
  final SharedPreferences? preferences;
  final bool Function()? expanded;
  final anchor = GlobalKey();
  int _last;
  late LocalFilmScope _scope;
  bool get _expanded => expanded?.call() == true;
  LocalFilmScope get scope => _scope == LocalFilmScope.pending
      ? _scope
      : !_expanded
      ? LocalFilmScope.matched
      : _scope == LocalFilmScope.matched
      ? LocalFilmScope.regular
      : _scope;
  bool get pending => scope == LocalFilmScope.pending;
  MovieSource? get source => switch (scope) {
    LocalFilmScope.regular => MovieSource.regular,
    LocalFilmScope.fc2 => MovieSource.fc2,
    LocalFilmScope.anime => MovieSource.anime,
    _ => null,
  };
  Widget get tab => Tab(
    key: anchor,
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('影片'),
        SizedBox(width: 4),
        Icon(FLucideIcons.chevronDown, size: 14),
      ],
    ),
  );
  void _changed() {
    if (!tabs.indexIsChanging) _last = tabs.index;
  }

  void select(bool value) =>
      selectScope(value ? LocalFilmScope.pending : LocalFilmScope.regular);
  void selectScope(LocalFilmScope value) {
    if (_scope == value) return;
    _scope = value;
    notifyListeners();
    unawaited(_remember(value));
  }

  Future<void> _remember(LocalFilmScope value) async {
    try {
      await preferences?.setString('localFilms.scope', value.name);
    } on Object {
      // A preference failure must not prevent filtering the current list.
    }
  }

  Future<void> onTap(int target) async {
    final repeated = _last == index && target == index;
    _last = target;
    if (target != index || !repeated) return;
    final context = anchor.currentContext;
    if (context == null) return;
    final choice = await chooseAppMenu<LocalFilmScope>(
      context,
      anchor: context,
      label: '本地影片筛选',
      items: [
        for (final value
            in _expanded
                ? [
                    LocalFilmScope.regular,
                    LocalFilmScope.fc2,
                    LocalFilmScope.anime,
                    LocalFilmScope.pending,
                  ]
                : [LocalFilmScope.matched, LocalFilmScope.pending])
          AppMenuItem(
            value: value,
            label: _labels[value]!,
            selected: scope == value,
          ),
      ],
    );
    if (context.mounted && tabs.index == index && choice != null) {
      selectScope(choice);
    }
  }

  @override
  void dispose() {
    tabs.removeListener(_changed);
    super.dispose();
  }
}
