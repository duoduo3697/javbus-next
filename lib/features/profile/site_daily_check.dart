import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/state/app_state.dart';
import 'site_account.dart';
import 'site_profile_provider.dart';

final siteDailyCheckProvider = NotifierProvider<SiteDailyCheck, String?>(
  SiteDailyCheck.new,
);

/// Wall time only detects clock jumps/suspend; site dates use HTTP + elapsed time.
class SiteDailyClock {
  final _watch = Stopwatch()..start();
  Duration get elapsed => _watch.elapsed;
  DateTime get wallTime => DateTime.now().toUtc();
}

final siteDailyClockProvider = Provider((ref) => SiteDailyClock());

abstract final class SiteDailyParser {
  static String? day(DateTime? utc, Duration? offset) =>
      utc == null || offset == null
      ? null
      : utc.toUtc().add(offset).toIso8601String().substring(0, 10);

  static String? latest(SiteTable rewards) {
    final dates = <String>[];
    for (final row in rewards.rows) {
      if (row.length < 6 ||
          !RegExp(r'^(?:每天登[录錄]|每日登[录錄])$').hasMatch(row.first.trim()) ||
          (int.tryParse(row[1]) ?? 0) <= 0) {
        continue;
      }
      final raw = row.last.trim().replaceAll('/', '-');
      final match = RegExp(
        r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})(?::(\d{2}))?$',
      ).firstMatch(raw);
      if (match == null) continue;
      final p = [for (var i = 1; i <= 6; i++) int.parse(match[i] ?? '0')];
      final date = DateTime.utc(p[0], p[1], p[2], p[3], p[4], p[5]);
      if (date.year == p[0] &&
          date.month == p[1] &&
          date.day == p[2] &&
          date.hour == p[3] &&
          date.minute == p[4] &&
          date.second == p[5]) {
        dates.add(raw);
      }
    }
    dates.sort();
    return dates.lastOrNull;
  }

  static bool earned(SiteTable rewards, String date) => rewards.rows.any(
    (r) =>
        r.length >= 6 &&
        RegExp(r'^(?:每天登[录錄]|每日登[录錄])$').hasMatch(r.first.trim()) &&
        (int.tryParse(r[1]) ?? 0) > 0 &&
        (int.tryParse(r[2]) ?? 0) > 0 &&
        latest(SiteTable(rewards.headers, [r]))?.startsWith('$date ') == true,
  );
}

class SiteDailyCheck extends Notifier<String?> with WidgetsBindingObserver {
  SiteDailyCheck({Future<void> Function(Duration)? wait})
    : _wait = wait ?? Future<void>.delayed;
  final Future<void> Function(Duration) _wait;
  bool busy = false;
  bool _foreground = true;
  int _generation = 0;
  final _checked = <String>{};
  DateTime? _serverTime, _wallTime;
  Duration? _offset, _sampleTick, _lastAttempt;
  String? _attemptMinute, _lastReward;

  SiteDailyClock get _clock => ref.read(siteDailyClockProvider);
  DateTime? get _now {
    final tick = _sampleTick, server = _serverTime, wall = _wallTime;
    if (tick == null || server == null || wall == null) return null;
    final elapsed = _clock.elapsed - tick;
    final drift = _clock.wallTime.difference(wall) - elapsed;
    if (elapsed.isNegative || drift.inSeconds.abs() > 5) return null;
    return server.add(elapsed);
  }

  void _reset() {
    _generation++;
    _serverTime = _wallTime = null;
    _offset = _sampleTick = _lastAttempt = null;
    _attemptMinute = _lastReward = null;
  }

  @override
  String? build() {
    final repo = ref.watch(siteAccountProvider);
    if (repo == null) return null;
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed => true,
      _ => false,
    };
    String? owner = repo.auth.user?.owner;
    var revision = repo.auth.revision;
    void changed() {
      if (!ref.mounted) return;
      final next = repo.auth.user?.owner;
      if (next != owner || revision != repo.auth.revision) {
        owner = next;
        revision = repo.auth.revision;
        _reset();
        state = null;
      }
      if (repo.auth.verified) unawaited(check());
    }

    repo.auth.addListener(changed);
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      repo.auth.removeListener(changed);
      WidgetsBinding.instance.removeObserver(this);
    });
    unawaited(Future<void>(changed));
    return null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _generation++;
    } else {
      unawaited(check());
    }
  }

  bool _valid(SiteAccountRepository repo, int ticket, int generation) =>
      ref.mounted &&
      _foreground &&
      _generation == generation &&
      repo.auth.verified &&
      repo.auth.revision == ticket;

  Future<void> check() async {
    if (!ref.mounted || !_foreground) return;
    final repo = ref.read(siteAccountProvider);
    if (busy || repo == null || !repo.auth.verified) return;
    final owner = repo.auth.user!.owner, ticket = repo.auth.revision;
    final current = _now;
    final date = SiteDailyParser.day(current, _offset);
    if (date != null && _checked.contains('$owner/$date')) {
      state = '今日登录奖励已核对';
      return;
    }
    // Unknown zone/failed reads are only coalesced briefly, never marked done.
    // Crossing any UTC minute bypasses this guard, including a site midnight.
    if (_lastAttempt != null &&
        _clock.elapsed - _lastAttempt! < const Duration(seconds: 30) &&
        (current == null && _serverTime == null ||
            current?.toIso8601String().substring(0, 16) == _attemptMinute)) {
      return;
    }
    busy = true;
    state = '正在核对登录奖励';
    final generation = _generation;
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        // An ordinary authenticated read may itself earn the daily reward.
        // No extra forum-index request or separate sign-in POST is needed.
        final rewards = await repo.credits('rewards');
        if (!_valid(repo, ticket, generation)) return;
        _serverTime = rewards.serverTime?.toUtc();
        _wallTime = _clock.wallTime;
        _sampleTick = _clock.elapsed;
        _offset = rewards.timeOffset;
        final day = SiteDailyParser.day(_now, _offset);
        final latest = SiteDailyParser.latest(rewards);
        if (day != null && SiteDailyParser.earned(rewards, day)) {
          final key = 'daily-login/$owner/$day';
          final store = ref.read(localStoreProvider);
          final saved = await store.records(key);
          if (!_valid(repo, ticket, generation)) return;
          if (!saved.containsKey(key)) {
            await store.writeRecord(
              key,
              jsonEncode({'date': day, 'confirmed': true}),
            );
          }
          if (!_valid(repo, ticket, generation)) return;
          _checked.add('$owner/$day');
          state = '今日登录奖励已核对';
          _refreshProfile(repo, latest);
          return;
        }
        if (attempt == 0) {
          // The first response may precede the site's reward write. One bounded
          // readback, cancelled by background/account changes; no polling.
          await _wait(const Duration(seconds: 1));
          if (!_valid(repo, ticket, generation)) return;
        } else {
          state = latest == null ? '尚未核对到登录奖励' : '最近登录奖励：$latest';
          _refreshProfile(repo, latest);
        }
      }
    } catch (_) {
      if (_valid(repo, ticket, generation)) {
        state = '登录奖励暂未核对，稍后可在积分记录查看';
      }
    } finally {
      busy = false;
      if (_valid(repo, ticket, generation)) {
        _lastAttempt = _clock.elapsed;
        _attemptMinute = _now?.toIso8601String().substring(0, 16);
      } else if (ref.mounted && _foreground && repo.auth.verified) {
        // A resume/login arriving during an older request gets its own check.
        unawaited(check());
      }
    }
  }

  void _refreshProfile(SiteAccountRepository repo, String? latest) {
    if (latest != null && latest != _lastReward) {
      _lastReward = latest;
      ref.invalidate(siteProfileProvider(repo.auth.user!.uid));
    }
  }
}
