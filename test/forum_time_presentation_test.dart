import 'package:dio/dio.dart' show CancelToken;
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/forum_thread_controller.dart';
import 'package:jnext/features/forum/forum_time.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'cache_snapshots_test.dart' show SnapshotForum;
import 'forum_live_test.dart' show threadFixture;
import 'javbus_test.dart' show client, body, FixtureAdapter;

import 'package:jnext/features/forum/javbus_forum_repository.dart';

import 'support.dart';
import 'support/native_settings_backup_fixture.dart'
    show FixtureForum, FixtureProfile;

import 'package:jnext/features/profile/profile_repository.dart';

class TimedSnapshots extends SnapshotForum implements ForumClock {
  TimedSnapshots({this.siteNow});
  @override
  DateTime? siteNow;
  @override
  ForumThreadPage get saved => ForumThreadPage(super.saved.item, [
    ForumReply(
      id: '201',
      author: '虚构作者',
      body: '虚构正文',
      floor: 1,
      time: '2026-12-2 19:59',
      pageUri: super.saved.uri,
    ),
  ], uri: super.saved.uri);
  ForumThreadPage? retryPage;
  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) => retryPage != null
      ? Future.value(retryPage)
      : super.thread(id, pageUrl: pageUrl, pid: pid);

  ForumThreadPage get fresh => ForumThreadPage(
    saved.item,
    saved.floors,
    uri: saved.uri,
    serverTime: DateTime.utc(2026, 12, 2, 12),
    timeOffset: const Duration(hours: 8),
  );
}

void main() {
  testWidgets(
    'native clock fixture renders production floors before and after calibration',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repository = FixtureForum();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            preferencesProvider.overrideWithValue(prefs),
            localStoreProvider.overrideWithValue(MemoryStore()),
            catalogProvider.overrideWithValue(TestCatalogRepository()),
            profileProvider.overrideWith(FixtureProfile.new),
            forumReadRepositoryProvider.overrideWithValue(repository),
          ],
          child: const JNextApp(initialLocation: '/post/javbus:post:101'),
        ),
      );
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('2026年12月2日 19:59'), findsOneWidget);
      repository.siteNow = DateTime.utc(2026, 12, 2, 20);
      repository.pending.complete(repository.page(calibrated: true));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('2026年12月2日 19:59'), findsOneWidget);
      expect(
        find.text('Synthetic text for copy verification.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    for (final warm in [false, true]) {
      testWidgets(
        'production post keeps its first time style after fresh data $size warm=$warm',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final repo = TimedSnapshots(
            siteNow: warm ? DateTime.utc(2026, 12, 2, 20) : null,
          );
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                preferencesProvider.overrideWithValue(prefs),
                localStoreProvider.overrideWithValue(MemoryStore()),
                catalogProvider.overrideWithValue(TestCatalogRepository()),
                forumReadRepositoryProvider.overrideWithValue(repo),
              ],
              child: const JNextApp(initialLocation: '/post/javbus:post:101'),
            ),
          );
          for (var i = 0; i < 25; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          final expected = warm ? '1 分钟前' : '2026年12月2日 19:59';
          expect(find.text(expected), findsOneWidget);
          repo.pending.complete(repo.fresh);
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 600));
          expect(find.text(expected), findsOneWidget);
          expect(find.text(warm ? '2026年12月2日 19:59' : '1 分钟前'), findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  test(
    'a cold preview stays absolute on failure and later retry success',
    () async {
      final repo = TimedSnapshots();
      final controller = ForumThreadController(repo, 'javbus:post:101');
      addTearDown(controller.dispose);
      final pending = controller.restore();
      await Future<void>.delayed(Duration.zero);
      expect(controller.displayNow, isNull);
      repo.pending.completeError(StateError('offline'));
      await pending;
      expect(controller.displayNow, isNull);
      expect(controller.floors, isNotEmpty);
      repo.retryPage = repo.fresh;
      final retried = controller.retry();
      await retried;
      expect(controller.displayNow, isNull);
      expect(controller.siteNow, isNotNull);
    },
  );

  test('live calibration is available to another controller and cleared on same-account relogin', () async {
    final adapter = FixtureAdapter(
      (_) => body(
        threadFixture(second: true, next: false)
            .replaceAll('authorposton_202', 'authorposton202')
            .replaceAll('2026-01-01 12:00', '2026-12-2 19:51:13')
            .replaceFirst('刚刚', '30 秒前'),
        headers: {
          'date': ['Wed, 02 Dec 2026 11:51:43 GMT'],
        },
      ),
    );
    final transport = client(adapter)
      ..replaceCookies(DefaultCookieJar(), owner: 'fixture:one');
    addTearDown(transport.close);
    final repository = JavbusForumRepository(transport);
    final first = ForumThreadController(repository, 'javbus:post:101');
    addTearDown(first.dispose);
    await first.refresh();
    expect(repository.siteNow, isNotNull);
    final second = ForumThreadController(repository, 'javbus:post:101');
    addTearDown(second.dispose);
    expect(second.siteNow, isNotNull);
    expect(ForumTime.label('2026-12-2 19:51:13', now: second.siteNow), '刚刚');
    transport.replaceCookies(DefaultCookieJar(), owner: 'fixture:one');
    expect(repository.siteNow, isNull);
  });
}
