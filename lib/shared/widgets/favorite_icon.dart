import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps only the pending visual state when a responsive page moves its button.
/// Confirmed collection state continues to belong to the existing repositories.
class FavoriteButtonController extends ChangeNotifier {
  bool _busy = false, _disposed = false;
  bool get busy => _busy;
  void setBusy(bool value) {
    if (_disposed || value == _busy) return;
    _busy = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class FavoriteIcon extends StatelessWidget {
  const FavoriteIcon({
    super.key,
    required this.selected,
    this.busy = false,
    this.size = 24,
  });
  final bool selected, busy;
  final double size;
  @override
  Widget build(BuildContext context) => busy
      ? const SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : Icon(
          selected ? Icons.favorite : Icons.favorite_border,
          semanticLabel: selected ? '取消收藏' : '收藏',
          color: selected ? context.theme.colors.primary : null,
          size: size,
        );
}
