import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/forum_time.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';
import 'package:jnext/features/forum/forum_thread_controller.dart';

import 'forum_live_test.dart' show threadFixture;
import 'javbus_test.dart' show page, client, body, FixtureAdapter;

void main() {
  test(
    'relative time boundaries, date cutover and cross-year recent posts',
    () {
      final now = DateTime.utc(2027, 1, 10, 12);
      for (final (age, expected) in <(Duration, String)>[
        (Duration.zero, '刚刚'),
        (const Duration(seconds: 59), '刚刚'),
        (const Duration(minutes: 1), '1 分钟前'),
        (const Duration(minutes: 59, seconds: 59), '59 分钟前'),
        (const Duration(hours: 1), '1 小时前'),
        (const Duration(hours: 23, minutes: 59), '23 小时前'),
        (const Duration(days: 1), '1 天前'),
        (const Duration(days: 6, hours: 23), '6 天前'),
        (const Duration(days: 7), '1月3日'),
        (const Duration(days: 11), '2026年12月30日'),
      ]) {
        expect(
          ForumTime.label(
            now.subtract(age).toIso8601String().substring(0, 19),
            now: now,
          ),
          expected,
        );
      }
      expect(
        ForumTime.label('2026-12-31 12:00', now: DateTime.utc(2027, 1, 2, 12)),
        '2 天前',
      );
      expect(ForumTime.full('發表於 2026-12-2 14:42'), '2026年12月2日 14:42');
      expect(ForumTime.full('2026-12-2 11:46:41'), '2026年12月2日 11:46:41');
    },
  );

  test(
    'unknown zone, invalid and future dates do not fabricate a relative age',
    () {
      expect(ForumTime.parse('2026-2-29 12:00'), isNull);
      expect(ForumTime.parse('2026-12-2 25:00'), isNull);
      expect(ForumTime.parse('2026-12-2'), isNull);
      expect(ForumTime.label('时间未提供', now: DateTime.utc(2026)), '时间未提供');
      expect(ForumTime.label('2026-12-2 14:42'), '2026年12月2日 14:42');
      expect(
        ForumTime.label(
          '2026-12-2 14:42',
          now: DateTime.utc(2026, 12, 2, 14, 41),
        ),
        '2026年12月2日 14:42',
      );
    },
  );

  test('same-response age constraints uniquely calibrate the source clock', () {
    final http = DateTime.utc(2026, 12, 2, 11, 51, 43);
    final anchors = [
      ('2026-12-2 11:46:41', '發表於 8 小時前'),
      ('2026-12-2 11:53:57', '發表於 7 小時前'),
    ];
    expect(ForumTime.offset(http, anchors), const Duration(hours: 8));
    expect(ForumTime.offset(http, [anchors.first]), isNull);
    expect(ForumTime.offset(null, anchors), isNull);
    expect(
      ForumTime.offset(http, [
        ...anchors,
        ('2026-12-2 11:51:13', '30 秒前'),
      ], previous: const Duration(hours: 8)),
      isNull,
    );
    expect(
      ForumTime.offset(http, [('2026-12-2 17:35:00', '1 分钟前')]),
      const Duration(hours: 5, minutes: 45),
    );
    expect(
      ForumTime.offset(http, [('2026-12-2 19:50', '1 分钟前')]),
      const Duration(hours: 8),
    );
  });

  test(
    'clock metadata survives old-page navigation but clears across accounts',
    () async {
      var recent = true;
      var conflict = false;
      final adapter = FixtureAdapter((o) {
        final markup = threadFixture(
          second: true,
          next: false,
        ).replaceAll('authorposton_202', 'authorposton202');
        var text = recent
            ? markup
                  .replaceAll('2026-01-01 12:00', '2026-12-2 19:51:13')
                  .replaceFirst('刚刚', '30 秒前')
            : markup
                  .replaceAll('2026-01-01 12:00', '2017-9-9 22:38:08')
                  .replaceFirst('刚刚', '2017-9-9 22:38:08');
        if (conflict) {
          text += markup
              .replaceAll('post_202', 'post_203')
              .replaceAll('authorposton202', 'authorposton203')
              .replaceAll('postnum202', 'postnum203')
              .replaceAll('2026-01-01 12:00', '2026-12-2 11:51:13')
              .replaceFirst('刚刚', '30 秒前');
        }
        return body(
          text,
          headers: {
            HttpHeaders.dateHeader: ['Wed, 02 Dec 2026 11:51:43 GMT'],
          },
        );
      });
      final transport = client(adapter)
        ..replaceCookies(DefaultCookieJar(), owner: 'fixture:one');
      final repo = JavbusForumRepository(transport);
      final controller = ForumThreadController(repo, 'javbus:post:101');
      await controller.refresh();
      expect(controller.floors.single.time, '2026-12-2 19:51:13');
      expect(
        controller.siteNow
            ?.difference(DateTime.utc(2026, 12, 2, 19, 51, 43))
            .inSeconds,
        0,
      );
      recent = false;
      await controller.refresh();
      expect(controller.siteNow, isNotNull);
      expect(
        ForumTime.label(
          controller.floors.single.time!,
          now: controller.siteNow,
        ),
        '2017年9月9日',
      );
      recent = true;
      conflict = true;
      await controller.refresh();
      expect(controller.siteNow, isNull);
      conflict = false;
      recent = false;
      await controller.refresh();
      expect(controller.siteNow, isNull);
      recent = true;
      await controller.refresh();
      expect(controller.siteNow, isNotNull);
      recent = false;
      transport.replaceCookies(DefaultCookieJar(), owner: 'fixture:two');
      await controller.refresh();
      expect(controller.siteNow, isNull);
      controller.dispose();
      transport.close();
    },
  );

  test('parser scopes time anchors to their own floor header', () {
    final markup = threadFixture(
      second: true,
      next: false,
    ).replaceAll('authorposton_202', 'authorposton202');
    final parsed = JavbusForumParser.thread(
      page(markup, path: '/forum/forum.php?mod=viewthread&tid=101&page=2'),
      'javbus:post:101',
    );
    expect(parsed.floors.single.time, '2026-01-01 12:00');
    expect(parsed.timeOffset, isNull);
  });
}
