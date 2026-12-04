import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/forum_models.dart';
import '../../shared/data/local_store.dart';
import '../../shared/state/app_state.dart';

final forumDraftsProvider = Provider<ForumDraftRepository>(
  (ref) => ForumDraftRepository(ref.read(localStoreProvider)),
);

class ForumDraftRepository {
  ForumDraftRepository(this.store);
  final LocalStore store;
  Future<void> _draftWrites = Future.value();
  Future<ForumDraft> readDraft(String key) async {
    await _draftWrites;
    final raw = await store.readDraft(key);
    if (raw == null) return const ForumDraft();
    return ForumDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveDraft(String key, ForumDraft? draft) {
    final operation = _draftWrites.then(
      (_) => store.writeDraft(
        key,
        draft == null || draft.isEmpty ? null : jsonEncode(draft.toJson()),
      ),
    );
    _draftWrites = operation.catchError((Object _) {});
    return operation;
  }
}
