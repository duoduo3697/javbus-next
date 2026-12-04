import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/features/forum/forum_preferences.dart';
import 'package:jnext/features/forum/forum_drafts.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'support.dart';

Future<SharedPreferences> preferences() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

void main() {
  test('forum preferences are independent, survive recreation, and tolerate stale categories', () async {
    final prefs = await preferences();
    final container = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    final controller = container.read(forumPreferencesProvider.notifier);
    await controller.select(
      ForumBoard.discussion,
      const ForumPreference(filter: '日本'),
    );
    await controller.select(
      ForumBoard.help,
      const ForumPreference(filter: '已上车', order: ForumOrder.updated),
    );
    container.dispose();
    final reopened = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    expect(
      reopened.read(forumPreferencesProvider)[ForumBoard.discussion]!.filter,
      '日本',
    );
    expect(
      reopened.read(forumPreferencesProvider)[ForumBoard.help]!.order,
      ForumOrder.updated,
    );
    reopened.dispose();
    await prefs.setString('forum.2', '{"filter":"removed","order":"unknown"}');
    final repaired = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
    );
    expect(
      repaired.read(forumPreferencesProvider)[ForumBoard.discussion]!.filter,
      isNull,
    );
    expect(
      repaired.read(forumPreferencesProvider)[ForumBoard.discussion]!.order,
      ForumOrder.published,
    );
    repaired.dispose();
  });

  test(
    'failed draft writes preserve saved content and do not block later saves',
    () async {
      final store = MemoryStore();
      final repository = ForumDraftRepository(store);
      const key = 'javbus:user:7:javbus:post:42:reply';
      const draft = ForumDraft(body: '保留的草稿');
      await repository.saveDraft(key, draft);
      store.failWrites = true;
      await expectLater(repository.saveDraft(key, null), throwsStateError);
      expect((await repository.readDraft(key)).body, draft.body);
      store.failWrites = false;
      await repository.saveDraft(key, const ForumDraft(body: '继续编辑'));
      expect((await repository.readDraft(key)).body, '继续编辑');
      await repository.saveDraft(key, null);
      expect((await repository.readDraft(key)).isEmpty, isTrue);
    },
  );
}
