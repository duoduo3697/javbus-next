import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/forum_models.dart';
import '../../shared/state/app_state.dart';

final forumPreferencesProvider =
    NotifierProvider<ForumPreferences, Map<ForumBoard, ForumPreference>>(
      ForumPreferences.new,
    );

class ForumPreferences extends Notifier<Map<ForumBoard, ForumPreference>> {
  @override
  Map<ForumBoard, ForumPreference> build() => {
    for (final board in ForumBoard.values) board: _read(board),
  };
  ForumPreference _read(ForumBoard board) {
    try {
      final raw = ref.read(preferencesProvider).getString('forum.${board.id}');
      if (raw == null) return const ForumPreference();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return ForumPreference(
        filter: board.filters.contains(json['filter'])
            ? json['filter'] as String
            : null,
        order: json['order'] == ForumOrder.updated.name
            ? ForumOrder.updated
            : ForumOrder.published,
      );
    } catch (_) {
      return const ForumPreference();
    }
  }

  Future<void> _pending = Future.value();
  Future<void> select(ForumBoard board, ForumPreference preference) {
    final operation = _pending.then((_) async {
      await ref
          .read(preferencesProvider)
          .setString(
            'forum.${board.id}',
            jsonEncode({
              'filter': preference.filter,
              'order': preference.order.name,
            }),
          );
      state = {...state, board: preference};
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}
