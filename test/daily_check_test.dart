import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_models.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_daily_check.dart';
import 'package:jnext/features/profile/site_profile_provider.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'javbus_test.dart' show FixtureAdapter, body, page;
import 'remaining_protocol_test.dart' show authenticated;
import 'auth_test.dart' show userPage;
import 'support.dart';

class TestClock extends SiteDailyClock {
  Duration tick = Duration.zero;
  DateTime serverBase = DateTime.utc(2026, 12, 2, 16);
  DateTime wallBase = DateTime.utc(2020);
  DateTime get server => serverBase.add(tick);
  @override
  Duration get elapsed => tick;
  @override
  DateTime get wallTime => wallBase.add(tick);
  void advance(Duration by) => tick += by;
}

ResponseBody rewardPage(
  TestClock clock, {
  String? stamp,
  String footer = '<footer>GMT+8</footer>',
  int cycle = 1,
  bool httpClock = true,
}) => body(
  '${userPage('123')}<div id="ct"><table class="dt">'
  '<tr><th>动作名称</th><th>总次数</th><th>周期次数</th><th>里程</th><th>金钱</th><th>最后奖励时间</th></tr>'
  '<tr><td>每天登录</td><td>10</td><td>$cycle</td><td>1</td><td>1</td>'
  '<td>${stamp ?? '${clock.server.add(const Duration(hours: 8)).toIso8601String().substring(0, 10)} 00:00'}</td></tr>'
  '</table></div>$footer',
  headers: httpClock
      ? {
          'date': [HttpDate.format(clock.server)],
        }
      : {},
);

class Harness {
  Harness(this.auth, this.adapter, this.clock, this.store, this.container);
  final AuthRepository auth;
  final FixtureAdapter adapter;
  final TestClock clock;
  final MemoryStore store;
  final ProviderContainer container;
  SiteDailyCheck get controller =>
      container.read(siteDailyCheckProvider.notifier);
  String? get state => container.read(siteDailyCheckProvider);
  static Future<Harness> create({
    TestClock? clock,
    ResponseBody Function(RequestOptions)? respond,
    Future<void> Function(Duration)? wait,
  }) async {
    final time = clock ?? TestClock();
    final adapter = FixtureAdapter(respond ?? (_) => rewardPage(time));
    final auth = await authenticated(adapter);
    final store = MemoryStore();
    final container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        localStoreProvider.overrideWithValue(store),
        siteDailyClockProvider.overrideWithValue(time),
        siteDailyCheckProvider.overrideWith(
          () => SiteDailyCheck(wait: wait ?? (_) async {}),
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      auth.dispose();
    });
    return Harness(auth, adapter, time, store, container);
  }

  Future<void> settle() async {
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(Duration.zero);
      if (!controller.busy) return;
    }
    fail('Daily check did not settle');
  }

  Future<void> check() async {
    await controller.check();
    await settle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => WidgetsBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    ),
  );

  test('confirmed site day suppresses all repeat requests and advances across midnight', () async {
    final h = await Harness.create();
    await h.check();
    expect(h.state, '今日登录奖励已核对');
    expect(h.adapter.calls, hasLength(1));
    expect(
      h.store.values.keys,
      contains('daily-login/javbus:user:123/2026-12-03'),
    );
    h.clock.advance(const Duration(hours: 12));
    h.controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await h.settle();
    expect(h.adapter.calls, hasLength(1));
    h.clock.advance(const Duration(hours: 12));
    h.controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await h.settle();
    expect(h.adapter.calls, hasLength(2));
    expect(
      h.store.values.keys,
      contains('daily-login/javbus:user:123/2026-12-04'),
    );
    expect(
      h.adapter.calls.every(
        (r) =>
            r.method == 'GET' &&
            r.uri.queryParameters['suboperation'] == 'creditrulelog',
      ),
      true,
    );
  });

  test('missing timezone still reads and reports the latest reward, never marks today done', () async {
    final clock = TestClock();
    final h = await Harness.create(
      clock: clock,
      respond: (_) => rewardPage(clock, footer: ''),
    );
    await h.check();
    expect(h.adapter.calls, hasLength(2));
    expect(h.state, '最近登录奖励：2026-12-03 00:00');
    expect(h.store.values, isEmpty);
    await h.check();
    expect(h.adapter.calls, hasLength(2));
  });

  test('unknown-zone coalescing never carries over the UTC minute at a possible midnight', () async {
    final clock = TestClock()
      ..serverBase = DateTime.utc(2026, 12, 2, 15, 59, 59);
    final h = await Harness.create(
      clock: clock,
      respond: (_) => rewardPage(clock, footer: ''),
    );
    await h.check();
    expect(h.state, '最近登录奖励：2026-12-02 00:00');
    clock.advance(const Duration(seconds: 2));
    await h.check();
    expect(h.adapter.calls, hasLength(4));
    expect(h.state, '最近登录奖励：2026-12-03 00:00');
  });

  test(
    'one delayed readback confirms a reward written after the first response',
    () async {
      final clock = TestClock();
      var calls = 0, waits = 0;
      final h = await Harness.create(
        clock: clock,
        respond: (_) =>
            rewardPage(clock, stamp: ++calls == 1 ? '2026-12-02 00:01' : null),
        wait: (delay) async {
          expect(delay, const Duration(seconds: 1));
          waits++;
        },
      );
      await h.check();
      expect(calls, 2);
      expect(waits, 1);
      expect(h.state, '今日登录奖励已核对');
    },
  );

  test('stale rewards stop after one readback and do not persist a false completion', () async {
    final clock = TestClock();
    final h = await Harness.create(
      clock: clock,
      respond: (_) => rewardPage(clock, stamp: '2026-12-02 23:59'),
    );
    await h.check();
    expect(h.adapter.calls, hasLength(2));
    expect(h.state, '最近登录奖励：2026-12-02 23:59');
    expect(h.store.values, isEmpty);
  });

  test(
    'missing HTTP clock never uses the device calendar to claim today',
    () async {
      final clock = TestClock();
      final h = await Harness.create(
        clock: clock,
        respond: (_) => rewardPage(clock, httpClock: false),
      );
      await h.check();
      expect(h.state, '最近登录奖励：2026-12-03 00:00');
      expect(h.store.values, isEmpty);
    },
  );

  test(
    'wall-clock jumps invalidate the cached clock instead of hiding a new day',
    () async {
      final h = await Harness.create();
      await h.check();
      h.clock.wallBase = h.clock.wallBase.add(const Duration(days: 1));
      h.clock.serverBase = h.clock.serverBase.add(const Duration(days: 1));
      await h.check();
      expect(h.adapter.calls, hasLength(2));
      expect(
        h.store.values.keys,
        contains('daily-login/javbus:user:123/2026-12-04'),
      );
    },
  );

  test('background cancels delayed readback; resume can check again', () async {
    final clock = TestClock(),
        waiting = Completer<void>(),
        release = Completer<void>();
    var calls = 0;
    final h = await Harness.create(
      clock: clock,
      respond: (_) =>
          rewardPage(clock, stamp: ++calls == 1 ? '2026-12-02 00:00' : null),
      wait: (_) {
        if (!waiting.isCompleted) waiting.complete();
        return release.future;
      },
    );
    final run = h.controller.check();
    await waiting.future;
    h.controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    release.complete();
    await run;
    expect(calls, 1);
    expect(h.store.values, isEmpty);
    h.controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await h.settle();
    expect(calls, 2);
    expect(h.state, '今日登录奖励已核对');
  });

  test(
    'account change during delayed readback cannot confirm the old account',
    () async {
      final clock = TestClock(),
          waiting = Completer<void>(),
          release = Completer<void>();
      var calls = 0;
      final h = await Harness.create(
        clock: clock,
        respond: (_) =>
            rewardPage(clock, stamp: ++calls == 1 ? '2026-12-02 00:00' : null),
        wait: (_) {
          if (!waiting.isCompleted) waiting.complete();
          return release.future;
        },
      );
      final run = h.controller.check();
      await waiting.future;
      h.auth.user = const SiteUser(uid: '456', name: '另一个虚构账号');
      h.auth.revision++;
      h.auth.notifyListeners();
      release.complete();
      await run;
      await h.settle();
      expect(
        h.store.values.keys,
        isNot(contains('daily-login/javbus:user:123/2026-12-03')),
      );
      expect(
        h.store.values.keys,
        contains('daily-login/javbus:user:456/2026-12-03'),
      );
    },
  );

  test('network failures do not mark completion or trigger an immediate retry loop', () async {
    final h = await Harness.create(
      respond: (_) => body('offline', status: 503),
    );
    await h.check();
    await h.check();
    expect(h.adapter.calls, hasLength(1));
    expect(h.store.values, isEmpty);
    expect(h.state, contains('暂未核对'));
    h.clock.advance(const Duration(seconds: 31));
    await h.check();
    expect(h.adapter.calls, hasLength(2));
  });

  test('a confirmed reward refreshes the current visible profile without favorite sync', () async {
    final clock = TestClock();
    var balance = '10', profileReads = 0;
    final h = await Harness.create(
      clock: clock,
      respond: (r) {
        if (r.uri.path == '/forum/') return body(userPage('123'));
        if (r.uri.queryParameters['do'] == 'profile') {
          profileReads++;
          return body(
            '${userPage('123')}<div class="u_profile"><h2>虚构用户</h2><ul><li><em>里程</em>$balance</li></ul></div>',
          );
        }
        balance = '11';
        return rewardPage(clock);
      },
    );
    final subscription = h.container.listen(
      siteProfileProvider('123'),
      (_, _) {},
    );
    addTearDown(subscription.close);
    await h.container.read(siteProfileProvider('123').future);
    await h.check();
    final fresh = await h.container.read(siteProfileProvider('123').future);
    expect(fresh.fields['里程'], '11');
    expect(profileReads, greaterThanOrEqualTo(2));
    expect(
      h.adapter.calls.any(
        (r) => r.method != 'GET' || r.uri.queryParameters['ac'] == 'favorite',
      ),
      false,
    );
  });

  test('invalid reward dates and invalid timezone minutes cannot confirm completion', () {
    expect(
      SiteAccountParser.timeOffset(page('<footer>GMT+8:99</footer>')),
      null,
    );
    expect(
      SiteDailyParser.latest(
        const SiteTable([], [
          ['每天登录', '1', '1', '1', '1', '2026-02-30 00:00'],
        ]),
      ),
      null,
    );
  });
}
