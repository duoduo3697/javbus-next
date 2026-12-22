import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/cache_snapshots.dart';
import 'forum_read_repository.dart';
import 'javbus_forum_parser.dart';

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
  final _pages = <int, ForumThreadPage>{};
  int _pageNumber(Uri uri) => int.parse(
    JavbusForumParser.canonicalThreadUri(uri).queryParameters['page']!,
  );
  Uri? get previous {
    final first = current;
    if (first == null || _pageNumber(first) <= 1) return null;
    final canonical = JavbusForumParser.canonicalThreadUri(first);
    return canonical.replace(
      queryParameters: {
        ...canonical.queryParameters,
        'page': '${_pageNumber(first) - 1}',
        'authorid': ?first.queryParameters['authorid'],
      },
    );
  }

  void _applyPage(ForumThreadPage page, {required bool replace}) {
    _relativeTime ??= siteNow != null;
    if (replace) {
      _pages.clear();
      comments.clear();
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
    comments.removeWhere((id, _) => !merged.containsKey(id));
    for (final floor in page.floors) {
      comments[floor.id] = FloorComments(floor);
    }
    current = _pages[numbers.first]!.uri;
    next = _pages[numbers.last]!.next;
    item = page.item;
    authorOnly = page.authorOnly ?? authorOnly;
    authorId =
        page.item.authorId ??
        floors.where((floor) => floor.floor == 1).firstOrNull?.authorId ??
        authorId;
  }

  bool loading = false;
  bool _loadingPrepend = false;
  bool get loadingEarlier => loading && _loadingPrepend;
  bool get failedEarlier => error != null && _failedPrepend;
  Object? error;
  int _generation = 0;
  bool _disposed = false;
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
  Future<void> retry({VoidCallback? beforeFresh}) => _load(
    _failedUri,
    replace: _failedReplace,
    pid: _failedPid,
    baseFloors: _failedBase,
    update: _failedUpdate,
    prepend: _failedPrepend,
    beforeFresh: beforeFresh,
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
  Future<void> refreshPage(Uri pageUrl) => _load(pageUrl, update: true);

  Future<void> earlier({VoidCallback? beforeFresh}) async {
    if (loading || previous == null) return;
    await _load(previous, prepend: true, beforeFresh: beforeFresh);
  }

  Future<void> more() async {
    if (loading || next == null) return;
    await _load(next, preview: true);
  }

  Future<void> _load(
    Uri? uri, {
    bool replace = false,
    bool update = false,
    bool prepend = false,
    String? pid,
    bool preview = false,
    Future<void> Function()? onPreview,
    VoidCallback? beforeFresh,
    List<ForumReply>? baseFloors,
  }) async {
    if (_disposed || (!replace && !update && loading)) return;
    final ticket = replace || update ? ++_generation : _generation;
    loading = true;
    _loadingPrepend = prepend;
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
        if (saved != null) {
          _applyPage(saved, replace: replace);
          _notify();
          await onPreview?.call();
          if (_disposed || ticket != _generation) return;
        }
      }
      final page = await repository.thread(id, pageUrl: uri, pid: pid);
      if (_disposed || ticket != _generation) return;
      beforeFresh?.call();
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
      if (replace) _visited.clear();
      _visited.add(page.uri);
      _readClock(page);
      _applyPage(page, replace: replace);
    } catch (e) {
      if (!_disposed && ticket == _generation) {
        if (e is CatalogAccessFailure) {
          item = null;
          floors = [];
          comments.clear();
          next = null;
          current = null;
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
