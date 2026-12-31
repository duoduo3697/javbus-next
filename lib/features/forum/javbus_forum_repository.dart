import 'package:dio/dio.dart' show CancelToken;

import '../../shared/data/catalog.dart';
import '../../shared/data/shared_reads.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/cache_snapshots.dart';
import '../library/javbus_client.dart';
import '../auth/auth_repository.dart';
import 'forum_read_repository.dart';
import 'javbus_forum_parser.dart';

class JavbusForumRepository
    implements ForumReadRepository, ForumSnapshots, ForumClock {
  JavbusForumRepository(
    this.client, {
    this.auth,
    this.cache,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  final DiskCache? cache;
  final AuthRepository? auth;
  Future<void> _ready() async {
    final current = auth;
    if (current != null && current.user != null && !current.verified) {
      await current.verify();
    }
  }

  final JavbusClient client;
  String _threadKey(String id, Uri? page) =>
      'v1/thread/${client.accountOwner}/$id/${JavbusForumParser.canonicalThreadUri(page ?? JavbusForumParser.threadUri(id))}/${page?.queryParameters['authorid'] ?? ''}';

  @override
  Future<ForumThreadPage?> cachedThread(String id, {Uri? pageUrl}) async {
    await _ready();
    if (auth != null && !auth!.verified) return null;
    if (pageUrl != null && JavbusForumParser.postId(pageUrl) != id) return null;
    final owner = client.accountOwner;
    final saved = await cache?.decode(
      _threadKey(id, pageUrl),
      CacheSnapshots.decodeThread,
    );
    if (owner != client.accountOwner || (auth != null && !auth!.verified)) {
      return null;
    }
    return saved?.item.id == id ? saved : null;
  }

  final _recent = <String, CatalogItem>{};
  final _pending = SharedReads<Uri, JavbusPage>();
  String? _owner;
  Duration? _timeOffset;
  int? _sessionRevision;
  DateTime? _siteTime;
  final _clock = Stopwatch();
  @override
  DateTime? get siteNow {
    _scope();
    if (auth != null && !auth!.verified) return null;
    return _siteTime?.add(_clock.elapsed);
  }

  void _readClock(ForumThreadPage page) {
    final server = page.serverTime, offset = page.timeOffset;
    _siteTime = server == null || offset == null
        ? null
        : server.toUtc().add(offset);
    _clock
      ..reset()
      ..start();
  }

  DateTime? _nextSearch;
  String? _lastKeyword;
  Future<ContentPage>? _searching;
  ContentPage? _lastSearch;

  // A new form POST consumes a search slot. Following a searchid does not.
  Future<ContentPage> _firstSearch(String keyword) async {
    await _ready();
    _scope();
    final owner = client.accountOwner;
    final pending = _searching;
    if (pending != null) {
      if (keyword == _lastKeyword) return pending;
      // The form may still be loading. Never queue a second POST. Wait for
      // the actual deadline instead of guessing when the first POST starts.
      if (_nextSearch == null) {
        try {
          await pending;
        } on CatalogFailure {
          // The previous request owns its result and any server deadline.
        }
      }
      if (client.accountOwner != owner) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
      throw ForumSearchLimit(_nextSearch ?? _now());
    }
    final until = _nextSearch;
    if (until != null && _now().isBefore(until)) {
      if (keyword == _lastKeyword && _lastSearch != null) return _lastSearch!;
      throw ForumSearchLimit(until);
    }
    _nextSearch = null;
    _lastSearch = null;
    _lastKeyword = keyword;
    late final Future<ContentPage> request;
    Future<ContentPage> run() async {
      try {
        final result = await _search(keyword, 0, null);
        if (owner != client.accountOwner || !identical(_searching, request)) {
          throw const CatalogAccessFailure('账号状态已变化');
        }
        return _lastSearch = result;
      } on CatalogFailure catch (error) {
        if (error.kind != CatalogFailureKind.rateLimited) rethrow;
        final limit = error is ForumSearchLimit
            ? error
            : ForumSearchLimit(_now().add(ForumSearchLimit.interval));
        if (identical(_searching, request)) _nextSearch = limit.retryAt;
        throw limit;
      } finally {
        if (identical(_searching, request)) _searching = null;
      }
    }

    request = run();
    return _searching = request;
  }

  void _scope() {
    if (_owner != client.accountOwner ||
        _sessionRevision != client.sessionRevision) {
      _owner = client.accountOwner;
      _sessionRevision = client.sessionRevision;
      _siteTime = null;
      _clock
        ..stop()
        ..reset();
      _recent.clear();
      _pending.clear();
      _timeOffset = null;
      _lastSearch = null;
      _searching = null;
      _nextSearch = null;
      _lastKeyword = null;
    }
  }

  Future<JavbusPage> _get(Uri uri, {CancelToken? cancelToken}) {
    _scope();
    return _pending.run(
      uri,
      (transport) => client.get(uri, cancelToken: transport),
      reader: cancelToken,
    );
  }

  CatalogItem _keep(CatalogItem item) {
    _scope();
    item = item.withPostFallback(_recent[item.id]);
    _recent.remove(item.id);
    _recent[item.id] = item;
    while (_recent.length > 128) {
      _recent.remove(_recent.keys.first);
    }
    return item;
  }

  @override
  CatalogItem? find(String id) {
    _scope();
    return _recent[id];
  }

  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    if (query.kind != ContentKind.post) throw const CatalogFailure('论坛列表类型无效');
    final term = query.keyword.trim();
    if (term.isNotEmpty) {
      return page == 0 ? _firstSearch(term) : _search(term, page, pageUrl);
    }
    final board = query.board;
    if (board == null) {
      throw const CatalogFailure('该论坛列表尚未接入');
    }
    final type = JavbusForumParser.typeId(board, query.filter);
    final uri =
        pageUrl ??
        (page == 0
            ? Uri.parse('$javbusOrigin/forum/forum.php').replace(
                queryParameters: {
                  'mod': 'forumdisplay',
                  'fid': '${board.id}',
                  'orderby': query.order.siteValue,
                  'typeid': ?type,
                  if (query.activity.seconds != null)
                    'dateline': '${query.activity.seconds}',
                  if (query.digestOnly) 'digest': '1',
                  if (query.pollsOnly) 'specialtype': 'poll',
                  'filter': type != null
                      ? 'typeid'
                      : query.digestOnly
                      ? 'digest'
                      : query.pollsOnly
                      ? 'specialtype'
                      : query.activity != ForumActivity.all
                      ? 'dateline'
                      : query.order == ForumOrder.published
                      ? 'author'
                      : query.order == ForumOrder.updated
                      ? 'lastpost'
                      : 'reply',
                },
              )
            : throw const CatalogFailure('缺少论坛下一页信息，请刷新'));
    if (!JavbusForumParser.matchesBoard(uri, query)) {
      throw const CatalogFailure('分页地址与当前板块不匹配');
    }
    await _ready();
    final result = JavbusForumParser.listing(await _get(uri), query, page);
    for (final item in result.items) {
      _keep(item);
    }
    return result;
  }

  Future<ContentPage> _search(String term, int page, Uri? pageUrl) async {
    final owner = client.accountOwner;
    void requireOwner() {
      if (owner != client.accountOwner) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
    }

    JavbusPage response;
    if (page == 0) {
      final start = await client.get(
        Uri.parse('$javbusOrigin/forum/search.php?mod=forum'),
      );
      JavbusForumParser.check(start);
      final form = start.document.querySelector(
        'form#scform,form[action*="search.php"]',
      );
      final action = form?.attributes['action'];
      if (form == null || action == null) {
        throw const CatalogFailure('未能读取论坛搜索表单，请重试');
      }
      final target = start.uri.resolve(action);
      if (!JavbusClient.isSiteUri(target) ||
          target.path != '/forum/search.php' ||
          target.queryParameters['mod'] != 'forum') {
        throw const CatalogFailure('论坛搜索地址异常');
      }
      final fields = <String, String>{'srchtxt': term};
      for (final input in form.querySelectorAll('input[type="hidden"][name]')) {
        final name = input.attributes['name']!;
        if (['formhash'].contains(name)) {
          fields[name] = input.attributes['value'] ?? '';
        }
      }
      if (fields['formhash']?.isNotEmpty != true) {
        throw const CatalogFailure('论坛搜索表单已失效，请重试');
      }
      final flag = form
          .querySelector('[name="searchsubmit"]')
          ?.attributes['value'];
      fields['searchsubmit'] = flag?.isNotEmpty == true ? flag! : 'yes';
      requireOwner();
      // Also protect against a timeout after the server accepted the POST.
      _nextSearch = _now().add(ForumSearchLimit.interval);
      response = await client.post(target, fields, referer: start.uri);
      requireOwner();
      if (!JavbusForumParser.matchesSearch(response.uri)) {
        JavbusForumParser.check(response);
        final raw = RegExp(
          r'''(?:location(?:\.href)?\s*=|location\.replace\()\s*['"]([^'"]+)''',
        ).firstMatch(response.source ?? '')?.group(1);
        final next = raw == null
            ? null
            : response.uri.resolve(raw.replaceAll('&amp;', '&'));
        if (next != null && JavbusForumParser.matchesSearch(next)) {
          response = await client.get(next);
        }
      }
    } else {
      if (pageUrl == null || !JavbusForumParser.matchesSearch(pageUrl)) {
        throw const CatalogFailure('搜索分页已失效，请重新搜索');
      }
      response = await client.get(pageUrl);
    }
    requireOwner();
    final result = JavbusForumParser.search(
      response,
      page,
      searchId: pageUrl?.queryParameters['searchid'],
    );
    for (final item in result.items) {
      _keep(item);
    }
    return result;
  }

  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) async {
    final generation = cache?.generation;
    await _ready();
    final owner = client.accountOwner, revision = client.sessionRevision;
    if (pid != null && !RegExp(r'^[1-9]\d*$').hasMatch(pid)) {
      throw const CatalogFailure('目标楼层标识无效');
    }
    final canonical = JavbusForumParser.threadUri(id);
    final uri = pid == null
        ? pageUrl ?? canonical
        : Uri.parse('$javbusOrigin/forum/forum.php').replace(
            queryParameters: {
              'mod': 'redirect',
              'goto': 'findpost',
              'ptid': canonical.queryParameters['tid']!,
              'pid': pid,
            },
          );
    if (pid == null && JavbusForumParser.postId(uri) != id) {
      throw const CatalogFailure('楼层分页与当前帖子不匹配');
    }
    late final ForumThreadPage result;
    try {
      result = JavbusForumParser.thread(
        await _get(uri, cancelToken: cancelToken),
        id,
        timeOffset: _timeOffset,
      );
    } on CatalogAccessFailure {
      if (owner != client.accountOwner || revision != client.sessionRevision) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
      await cache?.removePrefix('v1/thread/$owner/$id/');
      rethrow;
    }
    if (uri.queryParameters['authorid'] !=
        result.uri.queryParameters['authorid']) {
      throw const CatalogFailure('网站未确认楼主筛选，已有内容已保留');
    }
    if (owner != client.accountOwner || revision != client.sessionRevision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    _timeOffset = result.timeOffset;
    _readClock(result);
    final page = ForumThreadPage(
      _keep(result.item),
      result.floors,
      next: result.next,
      uri: result.uri,
      serverTime: result.serverTime,
      timeOffset: _timeOffset,
      authorOnly: result.authorOnly,
    );
    if (owner == client.accountOwner && (auth == null || auth!.verified)) {
      await cache?.writeJson(
        _threadKey(id, result.uri),
        CacheSnapshots.thread(page),
        generation: generation,
      );
    }
    if (owner != client.accountOwner || revision != client.sessionRevision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    return page;
  }

  @override
  Future<ForumCommentPage> comments(
    String id,
    String pid,
    Uri pageUrl, {
    CancelToken? cancelToken,
  }) async {
    await _ready();
    if (!JavbusForumParser.matchesComments(pageUrl, id, pid)) {
      throw const CatalogFailure('点评分页与当前楼层不匹配');
    }
    return JavbusForumParser.comments(
      await client.get(
        pageUrl,
        referer: JavbusForumParser.threadUri(id),
        cancelToken: cancelToken,
      ),
      id,
      pid,
    );
  }
}
