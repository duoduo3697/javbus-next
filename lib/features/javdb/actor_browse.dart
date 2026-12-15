import 'package:flutter/foundation.dart';

import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/catalog.dart';

enum ActorBrowseMode {
  recommendations('推荐'),
  monthly('演员月榜'),
  directory('演员目录');

  const ActorBrowseMode(this.label);
  final String label;
}

enum ActorGroup {
  newcomers('新人', 'new_actors'),
  monthly('月排名', 'monthly_actors'),
  recommended('推荐', 'recommend_actors');

  const ActorGroup(this.label, this.apiKey);
  final String label, apiKey;
}

/// Recommendation groups retain their own order, independent of the full list.
class ActorBrowseData {
  ActorBrowseData(Map<ActorGroup, List<CatalogItem>> groups)
    : groups = Map.unmodifiable({
        for (final entry in groups.entries)
          entry.key: List<CatalogItem>.unmodifiable(entry.value),
      });

  final Map<ActorGroup, List<CatalogItem>> groups;
  List<CatalogItem> get monthly => groups[ActorGroup.monthly] ?? const [];

  Map<String, Object?> snapshot() => {
    for (final entry in groups.entries)
      entry.key.name: entry.value.map(CacheSnapshots.item).toList(),
  };

  factory ActorBrowseData.decode(Map<String, dynamic> json) => ActorBrowseData({
    for (final entry in json.entries)
      ActorGroup.values.byName(entry.key): [
        for (final value in entry.value as List)
          (() {
            final item = CacheSnapshots.decodeItem(
              Map<String, dynamic>.from(value as Map),
            );
            if (item.kind != ContentKind.actress ||
                !item.id.startsWith('javdb:actress:')) {
              throw const FormatException('Invalid actor snapshot');
            }
            return item;
          })(),
      ],
  });
}

/// A manual refresh keeps the last readable result; stale loads never publish.
class ActorBrowseController extends ChangeNotifier {
  ActorBrowseController({required this.fetch, required this.cached});
  final Future<ActorBrowseData> Function() fetch;
  final Future<ActorBrowseData?> Function() cached;
  ActorBrowseData? data;
  Object? error;
  bool loading = false, _disposed = false;
  int _generation = 0;
  int get revision => _generation;

  Future<void> restore() => _load(preview: true);
  Future<void> refresh() => _load();

  Future<void> _load({bool preview = false}) async {
    if (_disposed || loading) return;
    final generation = ++_generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      if (preview) {
        final saved = await cached();
        if (_disposed || generation != _generation) return;
        if (saved != null) {
          data = saved;
          notifyListeners();
        }
      }
      final result = await fetch();
      if (_disposed || generation != _generation) return;
      data = result;
    } catch (failure) {
      if (_disposed || generation != _generation) return;
      if (failure is CatalogAccessFailure) data = null;
      error = failure;
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
