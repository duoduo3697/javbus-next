import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/cache_snapshots.dart';
import 'forum_read_repository.dart';

class FloorComments {
  FloorComments(ForumReply floor)
    : items = List.of(floor.comments),
      next = floor.commentNext,
      total = floor.commentTotal;
  List<ForumComment> items;
  Uri? next;
  int? total;
  int visible = 2;
  bool loading = false;
  Object? error;
  final visited = <Uri>{};
  bool get hasMore => visible < items.length || next != null;
}

class ForumThreadController extends ChangeNotifier {
  ForumThreadController(this.repository, this.id, {this.originalFloorNumbers});
  final Map<String, int?>? originalFloorNumbers;
  ForumReply _numbered(ForumReply floor) => originalFloorNumbers == null
      ? floor
      : floor.withFloor(originalFloorNumbers![floor.id]);
  final ForumReadRepository repository;
  final String id;
  CatalogItem? item;
  String? authorId;
  List<ForumReply> floors = [];
  final comments = <String, FloorComments>{};
  Uri? next, current, authorOnly;
  bool loading = false;
  Object? error;
  int _generation = 0;
  bool _disposed = false;
  DateTime? _siteTime;
  final _clock = Stopwatch();
  DateTime? get siteNow => _siteTime?.add(_clock.elapsed);
  void _readClock(ForumThreadPage page) {
    final server = page.serverTime, offset = page.timeOffset;
    _siteTime = server == null || offset == null
        ? null
        : server.toUtc().add(offset);
    _clock
      ..reset()
      ..start();
  }

  final _visited = <Uri>{};
  Uri? _failedUri;
  bool _failedReplace = true;
  String? _failedPid;
  List<ForumReply>? _failedBase;
  Future<void> retry() => _load(
    _failedUri,
    replace: _failedReplace,
    pid: _failedPid,
    baseFloors: _failedBase,
  );
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refresh({Uri? pageUrl, String? pid}) =>
      _load(pageUrl, replace: true, pid: pid);
  Future<void> restore({
    Uri? pageUrl,
    String? pid,
    Future<void> Function()? onPreview,
    VoidCallback? beforeFresh,
  }) => _load(
    pageUrl,
    replace: true,
    pid: pid,
    preview: true,
    onPreview: onPreview,
    beforeFresh: beforeFresh,
  );
  Future<void> more() async {
    if (loading || next == null) return;
    await _load(next, preview: true);
  }

  Future<void> _load(
    Uri? uri, {
    bool replace = false,
    String? pid,
    bool preview = false,
    Future<void> Function()? onPreview,
    VoidCallback? beforeFresh,
    List<ForumReply>? baseFloors,
  }) async {
    if (_disposed || (!replace && loading)) return;
    final ticket = replace ? ++_generation : _generation;
    loading = true;
    error = null;
    _notify();
    final previousFloors = List<ForumReply>.of(baseFloors ?? floors);
    final previousIds = previousFloors.map((f) => f.id).toSet();
    try {
      if (!replace && _visited.contains(uri)) {
        throw const CatalogFailure('楼层分页重复，已有回复已保留');
      }
      if (preview && pid == null && repository is ForumSnapshots) {
        final saved = await (repository as ForumSnapshots).cachedThread(
          id,
          pageUrl: uri,
        );
        if (_disposed || ticket != _generation) return;
        if (saved != null) {
          item = saved.item;
          floors = <String, ForumReply>{
            if (!replace)
              for (final f in floors) f.id: f,
            for (final f in saved.floors) f.id: _numbered(f),
          }.values.toList();
          if (replace) comments.clear();
          for (final f in saved.floors) {
            comments[f.id] = FloorComments(f);
          }
          current = replace ? saved.uri : current;
          next = saved.next;
          authorOnly = saved.authorOnly;
          authorId = saved.item.authorId;
          _notify();
          await onPreview?.call();
          if (_disposed || ticket != _generation) return;
        }
      }
      final page = await repository.thread(id, pageUrl: uri, pid: pid);
      if (_disposed || ticket != _generation) return;
      beforeFresh?.call();
      if (!replace && _visited.contains(page.uri)) {
        throw const CatalogFailure('网站返回了重复楼层页，已有回复已保留');
      }
      if (!replace &&
          page.next != null &&
          page.floors.every((f) => previousIds.contains(f.id))) {
        throw const CatalogFailure('楼层分页未推进，已有回复已保留');
      }
      if (replace) {
        _visited.clear();
        comments.clear();
      }
      _visited.add(page.uri);
      item = page.item;
      // Later pages may omit the topic header and first floor.
      authorId =
          page.item.authorId ??
          page.floors
              .where((floor) => floor.floor == 1)
              .firstOrNull
              ?.authorId ??
          authorId;
      floors = <String, ForumReply>{
        if (!replace)
          for (final floor in previousFloors) floor.id: floor,
        for (final floor in page.floors) floor.id: _numbered(floor),
      }.values.toList();
      comments.removeWhere((id, _) => !floors.any((floor) => floor.id == id));
      for (final floor in page.floors) {
        comments[floor.id] = FloorComments(floor);
      }
      current = replace ? page.uri : current;
      next = page.next;
      authorOnly = page.authorOnly ?? authorOnly;
      _readClock(page);
    } catch (e) {
      if (!_disposed && ticket == _generation) {
        if (e is CatalogAccessFailure) {
          item = null;
          floors = [];
          comments.clear();
          next = null;
        }
        error = e;
        _failedUri = uri;
        _failedReplace = replace;
        _failedPid = pid;
        _failedBase = previousFloors;
      }
    } finally {
      if (!_disposed && ticket == _generation) {
        loading = false;
        _notify();
      }
    }
  }

  Future<void> moreComments(String pid) async {
    final state = comments[pid];
    if (state == null || state.loading || !state.hasMore) return;
    final ticket = _generation, target = state.visible + 5;
    state.loading = true;
    state.error = null;
    _notify();
    try {
      while (state.items.length < target && state.next != null) {
        final uri = state.next!;
        if (state.visited.contains(uri)) {
          throw const CatalogFailure('点评分页重复，已有点评已保留');
        }
        final page = await repository.comments(id, pid, uri);
        if (_disposed || ticket != _generation) return;
        final merged = <String, ForumComment>{
          for (final c in state.items) c.id: c,
          for (final c in page.items) c.id: c,
        }.values.toList();
        if (merged.length == state.items.length && page.next != null) {
          throw const CatalogFailure('点评分页未推进，已有点评已保留');
        }
        state.visited.add(uri);
        state.items = merged;
        state.next = page.next;
        state.total = page.total ?? state.total;
      }
      state.visible = target.clamp(0, state.items.length);
    } catch (e) {
      if (!_disposed && ticket == _generation) state.error = e;
    } finally {
      if (!_disposed && ticket == _generation) {
        state.loading = false;
        _notify();
      }
    }
  }

  Future<void> refreshFloor(String pid, Uri pageUrl) async {
    final ticket = ++_generation;
    loading = false;
    final page = await repository.thread(id, pageUrl: pageUrl);
    if (_disposed || ticket != _generation) return;
    _readClock(page);
    final updated = page.floors.where((f) => f.id == pid).firstOrNull;
    if (updated == null) throw const CatalogFailure('目标楼层暂不可用，已有内容已保留');
    floors = [
      for (final f in floors)
        if (f.id == pid) _numbered(updated) else f,
    ];
    final previous = comments[pid];
    final state = FloorComments(updated);
    if (previous != null) {
      state.visible = previous.visible.clamp(0, state.items.length);
    }
    comments[pid] = state;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _clock.stop();
    super.dispose();
  }
}
