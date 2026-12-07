import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';

// Pane selection belongs to the board; resizing only changes its presentation.
final forumSelectionProvider = NotifierProvider.autoDispose
    .family<ForumSelection, String?, ForumBoard>(ForumSelection.new);

class ForumSelection extends Notifier<String?> {
  ForumSelection(this.board);
  final ForumBoard board;
  @override
  String? build() => null;
  void select(String? id) => state = id;
}

final forumTabProvider = NotifierProvider<ForumTab, ForumBoard>(ForumTab.new);

class ForumTab extends Notifier<ForumBoard> {
  @override
  ForumBoard build() => ForumBoard.discussion;
  void select(ForumBoard board) => state = board;
}

class ForumPaneLayout extends InheritedWidget {
  const ForumPaneLayout({super.key, required this.split, required super.child});
  final bool split;
  static bool splitOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ForumPaneLayout>()!.split;
  @override
  bool updateShouldNotify(ForumPaneLayout oldWidget) =>
      split != oldWidget.split;
}
