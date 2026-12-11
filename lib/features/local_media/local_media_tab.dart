import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/app_menu.dart';

/// Resets on entry from another tab, including horizontal swipes.
class LocalFilmFilter extends ChangeNotifier {
  LocalFilmFilter(this.tabs, {required this.index}) : _last = tabs.index {
    tabs.addListener(_changed);
  }
  final TabController tabs;
  final int index;
  final anchor = GlobalKey();
  int _last;
  bool pending = false;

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
    if (tabs.indexIsChanging || _last == tabs.index) return;
    _last = tabs.index;
    if (_last == index) select(false);
  }

  void select(bool value) {
    if (pending == value) return;
    pending = value;
    notifyListeners();
  }

  Future<void> onTap(int target) async {
    final repeated = _last == index && target == index;
    _last = target;
    if (target != index) return;
    if (!repeated) {
      select(false);
      return;
    }
    final context = anchor.currentContext;
    if (context == null) return;
    final choice = await chooseAppMenu<bool>(
      context,
      anchor: context,
      label: '本地影片筛选',
      items: [
        AppMenuItem(value: false, label: '已匹配', selected: !pending),
        AppMenuItem(value: true, label: '未匹配', selected: pending),
      ],
    );
    if (context.mounted && tabs.index == index && choice != null) {
      select(choice);
    }
  }

  @override
  void dispose() {
    tabs.removeListener(_changed);
    super.dispose();
  }
}
