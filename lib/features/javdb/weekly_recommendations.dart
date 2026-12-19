import 'package:flutter/foundation.dart';

import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/catalog.dart';
import 'javdb_models.dart';

class RecommendationPeriod {
  const RecommendationPeriod(this.id, this.createdAt);
  final int id;
  final DateTime createdAt;

  String get label {
    final date = createdAt.toLocal();
    final year = date.year == DateTime.now().year ? '' : '${date.year}年';
    return '$year${date.month}月${date.day}日';
  }

  factory RecommendationPeriod.parse(Map<String, dynamic> raw) {
    final id = int.tryParse('${raw['period']}');
    final date = DateTime.tryParse('${raw['created_at']}');
    if (id == null || id < 1 || date == null) {
      throw const CatalogFailure('推荐期次数据异常，请重试');
    }
    return RecommendationPeriod(id, date);
  }

  Map<String, Object?> snapshot() => {
    'period': id,
    'created_at': createdAt.toIso8601String(),
  };
}

class RecommendationPeriodsPage {
  const RecommendationPeriodsPage(this.items, this.nextPage);
  final List<RecommendationPeriod> items;
  final int? nextPage;

  factory RecommendationPeriodsPage.parse(
    Map<String, dynamic> raw, {
    required int page,
    required int limit,
  }) {
    if (raw['current_page'] != page) {
      throw const CatalogFailure('推荐期次分页不匹配，请重试');
    }
    final rows = javdbItems(raw, 'periods');
    final items = rows.map(RecommendationPeriod.parse).toList();
    if (items.map((p) => p.id).toSet().length != items.length) {
      throw const CatalogFailure('推荐期次重复，请重试');
    }
    return RecommendationPeriodsPage(
      items,
      items.length < limit || raw['has_more'] == false ? null : page + 1,
    );
  }
}

class WeeklyRecommendations {
  const WeeklyRecommendations(this.period, this.items, {this.issue});
  final int period;
  final RecommendationPeriod? issue;
  final List<CatalogItem> items;
  String get label => issue?.label ?? '第 $period 期';

  Map<String, Object?> snapshot() => {
    'period': period,
    'issue': issue?.snapshot(),
    'items': items.map(CacheSnapshots.item).toList(),
  };

  factory WeeklyRecommendations.decode(Map<String, dynamic> raw) {
    final period = raw['period'] as int;
    final issue = raw['issue'] == null
        ? null
        : RecommendationPeriod.parse(javdbObject(raw['issue']));
    final items = [
      for (final value in raw['items'] as List)
        CacheSnapshots.decodeItem(javdbObject(value)),
    ];
    if (period < 1 ||
        (issue != null && issue.id != period) ||
        items.any(
          (item) =>
              !item.id.startsWith('javdb:movie:') ||
              item.kind != ContentKind.movie ||
              !const [
                MovieSource.regular,
                MovieSource.fc2,
              ].contains(item.movieSource),
        )) {
      throw const FormatException('Invalid recommendation snapshot');
    }
    return WeeklyRecommendations(period, items, issue: issue);
  }
}

/// One finite issue, manually refreshed; stale and disposed loads never publish.
class WeeklyRecommendationsController extends ChangeNotifier {
  WeeklyRecommendationsController({required this.fetch, required this.cached});
  final Future<WeeklyRecommendations> Function() fetch;
  final Future<WeeklyRecommendations?> Function() cached;
  WeeklyRecommendations? data;
  Object? error;
  bool loading = false, _disposed = false;
  int revision = 0;

  Future<void> restore() => _load(preview: true);
  Future<void> refresh() => _load();
  Future<void> _load({bool preview = false}) async {
    if (_disposed || loading) return;
    final ticket = ++revision;
    loading = true;
    error = null;
    notifyListeners();
    try {
      if (preview) {
        final saved = await cached();
        if (_disposed || ticket != revision) return;
        if (saved != null) {
          data = saved;
          notifyListeners();
        }
      }
      final result = await fetch();
      if (!_disposed && ticket == revision) data = result;
    } catch (failure) {
      if (_disposed || ticket != revision) return;
      if (failure is CatalogAccessFailure) data = null;
      error = failure;
    } finally {
      if (!_disposed && ticket == revision) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    revision++;
    super.dispose();
  }
}
