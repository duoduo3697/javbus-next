import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/cache_snapshots.dart';
import 'forum_read_repository.dart';
import 'javbus_forum_parser.dart';

class FloorComments extends ChangeNotifier {
  FloorComments(ForumReply floor)
    : _pid = floor.id,
      items = List.of(floor.comments),
      next = floor.commentNext,
      total = floor.commentTotal;
  final String _pid;
  List<ForumComment> items;
  Uri? next;
  int? total;
  int visible = 2;
  bool _loading = false;
  bool get loading => _loading;
  void _setLoading(bool value) {
    _loading = value;
    notifyListeners();
  }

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
  Uri? next, authorOnly;
  Uri? _current, _previous;
  Uri? get current => _current;
  Uri? get previous => _previous;
  final _pages = <int, ForumThreadPage>{};
  int _pageNumber(Uri uri) => int.parse(
    JavbusForumParser.canonicalThreadUri(uri).queryParameters['page']!,
  );
  void _clearComments() {
    for (final state in comments.values) {
      state.dispose();
    }
    comments.clear();
  }

  void _applyPage(ForumThreadPage page, {required bool replace}) {
    _relativeTime ??= siteNow != null;
    if (replace) {
      _pages.clear();
      _clearComments();
    }
    _pages[_pageNumber(page.uri)] = page;
    final numbers = _pages.keys.toList()..sort();
    final merged = <String, ForumReply>{};
    for (final number in numbers) {
      for (final floor in _pages[number]!.floors) {
        merged[floor.id] = _numbered(floor);
      }
    }
    floors = merged.values.toList();
    comments.removeWhere((id, state) {
      if (merged.containsKey(id)) return false;
      state.dispose();
      return true;
    });
    for (final floor in page.floors) {
      comments[floor.id]?.dispose();
      comments[floor.id] = FloorComments(floor);
    }
    _current = _pages[numbers.first]!.uri;
    // Both scroll direction and the first-floor action use this boundary.
    _previous = null;
    if (numbers.first > 1) {
      final uri = JavbusForumParser.threadUri(id, page: numbers.first - 1);
      final author = current!.queryParameters['authorid'];
      _previous = author == null
          ? uri
          : uri.replace(
              queryParameters: {...uri.queryParameters, 'authorid': author},
            );
    }
    next = _pages[numbers.last]!.next;
    item = page.item;
    authorOnly = page.authorOnly ?? authorOnly;
    authorId =
        page.item.authorId ??
        floors.where((floor) => floor.floor == 1).firstOrNull?.authorId ??
        authorId;
  }

  bool loading = false;
  bool _loadingPrepend = false, _loadingNext = false, _showingPreview = false;
  bool get loadingEarlier => loading && _loadingPrepend && !_showingPreview;
  bool get loadingMore => loading && _loadingNext && !_showingPreview;
  bool get failedEarlier => error != null && _failedPrepend;
  Object? error;
  int _generation = 0;
  bool _disposed = false;
  final _pending = <CancelToken, FloorComments?>{};

  Future<T> _read<T>(
    Future<T> Function(CancelToken) start, {
    FloorComments? floor,
  }) async {
    final token = CancelToken();
    _pending[token] = floor;
    try {
      return await start(token);
    } finally {
      _pending.remove(token);
    }
  }

  void _cancelPending() {
    _generation++;
    for (final entry in _pending.entries) {
      entry.key.cancel();
      // A page refresh can retain the floor whose comments were loading.
      final floor = entry.value;
      if (!_disposed && floor != null && comments[floor._pid] == floor) {
        floor._setLoading(false);
      }
    }
    _pending.clear();
  }

  DateTime? _siteTime;
  final _clock = Stopwatch();
  DateTime? get siteNow =>
      _siteTime?.add(_clock.elapsed) ??
      (repository is ForumClock ? (repository as ForumClock).siteNow : null);

  bool? _relativeTime;

  /// Choose once when the first content is ready, including a disk preview.
  /// A later response may update the content but never flips its time style.
  DateTime? get displayNow => _relativeTime == false ? null : siteNow;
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
  bool _failedReplace = true, _failedUpdate = false, _failedPrepend = false;
  String? _failedPid;
  List<ForumReply>? _failedBase;
  Future<void> retry() => _load(
    _failedUri,
    replace: _failedReplace,
    pid: _failedPid,
    baseFloors: _failedBase,
    update: _failedUpdate,
    prepend: _failedPrepend,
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
    Future<void> Function()? beforeFresh,
  }) => _load(
    pageUrl,
    replace: true,
    pid: pid,
    preview: true,
    onPreview: onPreview,
    beforeFresh: beforeFresh,
  );
  Future<void> refreshPage(Uri pageUrl) => _load(pageUrl, update: true);

  Future<void> earlier({Future<void> Function()? beforeFresh}) async {
    if (loading || previous == null) return;
    await _load(
      previous,
      prepend: true,
      preview: true,
      beforeFresh: beforeFresh,
    );
  }

  Future<void> more() async {
    if (loading || next == null) return;
    await _load(next, preview: true);
  }

  // A duplicate or mismatched snapshot must not advance the page boundary.
  bool _matchesPrevious(ForumThreadPage page, Uri? uri, Set<String> known) =>
      uri != null &&
      JavbusForumParser.postId(page.uri) == id &&
      _pageNumber(page.uri) == _pageNumber(uri) &&
      page.uri.queryParameters['authorid'] == uri.queryParameters['authorid'] &&
      page.floors.any((floor) => !known.contains(floor.id));

  Future<void> _load(
    Uri? uri, {
    bool replace = false,
    bool update = false,
    bool prepend = false,
    String? pid,
    bool preview = false,
    Future<void> Function()? onPreview,
    Future<void> Function()? beforeFresh,
    List<ForumReply>? baseFloors,
  }) async {
    if (_disposed || (!replace && !update && loading)) return;
    if (replace || update) _cancelPending();
    final ticket = _generation;
    loading = true;
    _loadingPrepend = prepend;
    _loadingNext = !replace && !update && !prepend;
    _showingPreview = false;
    error = null;
    _notify();
    final previousFloors = List<ForumReply>.of(baseFloors ?? floors);
    final previousIds = previousFloors.map((f) => f.id).toSet();
    try {
      if (!replace && !update && _visited.contains(uri)) {
        throw const CatalogFailure('楼层分页重复，已有回复已保留');
      }
      if (preview && pid == null && repository is ForumSnapshots) {
        final saved = await (repository as ForumSnapshots).cachedThread(
          id,
          pageUrl: uri,
        );
        if (_disposed || ticket != _generation) return;
        if (saved != null &&
            (!prepend || _matchesPrevious(saved, uri, previousIds))) {
          _showingPreview = true;
          _applyPage(saved, replace: replace);
          _notify();
          await onPreview?.call();
          if (_disposed || ticket != _generation) return;
        }
      }
      final page = await _read(
        (token) =>
            repository.thread(id, pageUrl: uri, pid: pid, cancelToken: token),
      );
      if (_disposed || ticket != _generation) return;
      if (!replace &&
          uri != null &&
          _pageNumber(page.uri) != _pageNumber(uri)) {
        throw const CatalogFailure('网站未返回请求的相邻楼层页，已有回复已保留');
      }
      if (!replace && !update && _visited.contains(page.uri)) {
        throw const CatalogFailure('网站返回了重复楼层页，已有回复已保留');
      }
      if (!replace &&
          !update &&
          (prepend || page.next != null) &&
          page.floors.every((f) => previousIds.contains(f.id))) {
        throw const CatalogFailure('楼层分页未推进，已有回复已保留');
      }
      // Only successful replacements may wait for the current gesture.
      // Access failures must still clear the preview immediately.
      if (_showingPreview && beforeFresh != null) {
        await beforeFresh();
        if (_disposed || ticket != _generation) return;
      }
      if (replace) _visited.clear();
      _visited.add(page.uri);
      _readClock(page);
      _applyPage(page, replace: replace);
    } catch (e) {
      if (!_disposed && ticket == _generation) {
        if (e is CatalogAccessFailure) {
          item = null;
          floors = [];
          _clearComments();
          next = null;
          _current = null;
          _previous = null;
          _pages.clear();
        }
        error = e;
        _failedUri = uri;
        _failedReplace = replace;
        _failedUpdate = update;
        _failedPrepend = prepend;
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
    if (_disposed || state == null || state.loading || !state.hasMore) return;
    final ticket = _generation, target = state.visible + 5;
    bool active() =>
        !_disposed && ticket == _generation && comments[pid] == state;
    state.error = null;
    state._setLoading(true);
    try {
      while (state.items.length < target && state.next != null) {
        final uri = state.next!;
        if (state.visited.contains(uri)) {
          throw const CatalogFailure('点评分页重复，已有点评已保留');
        }
        final page = await _read(
          (token) => repository.comments(id, pid, uri, cancelToken: token),
          floor: state,
        );
        if (!active()) return;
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
      if (active()) state.error = e;
    } finally {
      if (active()) state._setLoading(false);
    }
  }

  Future<void> refreshFloor(String pid, Uri pageUrl) async {
    if (_disposed) return;
    _cancelPending();
    loading = false;
    final ticket = _generation;
    final page = await repository.thread(id, pageUrl: pageUrl);
    if (_disposed || ticket != _generation) return;
    _readClock(page);
    final updated = page.floors.where((f) => f.id == pid).firstOrNull;
    if (updated == null) throw const CatalogFailure('目标楼层暂不可用，已有内容已保留');
    floors = [
      for (final f in floors)
        if (f.id == pid) _numbered(updated) else f,
    ];
    final number = _pageNumber(page.uri);
    final saved = _pages[number];
    if (saved != null) {
      _pages[number] = ForumThreadPage(
        saved.item,
        [
          for (final floor in saved.floors)
            if (floor.id == pid) updated else floor,
        ],
        uri: saved.uri,
        next: saved.next,
        authorOnly: saved.authorOnly,
      );
    }
    final previous = comments[pid];
    final state = FloorComments(updated);
    if (previous != null) {
      state.visible = previous.visible.clamp(0, state.items.length);
      previous.dispose();
    }
    comments[pid] = state;
    _notify();
  }

  /// The route can be popped before its exit animation disposes the widgets.
  void stopReading() {
    if (_disposed) return;
    _disposed = true;
    _cancelPending();
    _clock.stop();
  }

  @override
  void dispose() {
    stopReading();
    _clearComments();
    super.dispose();
  }
}
