import 'dart:convert';
import 'dart:math';

import '../../shared/data/catalog.dart';
import '../../shared/data/local_store.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/cache_snapshots.dart';
import 'javbus_client.dart';
import 'javbus_parser.dart';
import '../forum/forum_read_repository.dart';
import '../forum/javbus_forum_parser.dart';

typedef _CatalogSession = (String, int);
typedef _PageRead = ({
  Uri uri,
  MovieRange? range,
  _CatalogSession session,
  int favorites,
  CacheGeneration? generation,
});

/// Site catalog and saved summaries; failures never fall back to fictional data.
class JavbusCatalogRepository implements CatalogRepository, CatalogSnapshots {
  JavbusCatalogRepository(
    this.store, {
    JavbusClient? client,
    this.forum,
    this.selectedRange,
    this.cache,
    this.observePage,
  }) : client = client ?? JavbusClient();
  final LocalStore store;
  final JavbusClient client;
  final ForumReadRepository? forum;
  final MovieRange Function()? selectedRange;
  final DiskCache? cache;
  final Future<void> Function(JavbusPage)? observePage;
  String get _owner => client.accountOwner ?? 'public';
  _CatalogSession get _session => (_owner, client.sessionRevision);
  final _pending = <_PageRead, Future<JavbusPage>>{};
  final Map<String, CatalogItem> _recent = {};
  // A freshly parsed page without resource controls must not trigger a second
  // immediate detail request. A manual retry or a disk snapshot may fetch it.
  final _missingControls = Expando<bool>();

  void _checkSession(_CatalogSession session) {
    if (session != _session) throw const CatalogAccessFailure('账号状态已变化');
  }

  // Only catalog reads share a pending response. Each consumer still validates
  // its own results, e.g. an actor profile and the first page of their works.
  Future<JavbusPage> _readPage(Uri uri, {MovieRange? range}) async {
    final key = (
      uri: uri,
      range: range,
      session: _session,
      favorites: client.favoriteRevision,
      generation: cache?.generation,
    );
    final request = _pending.putIfAbsent(key, () {
      return client.get(uri, movieRange: range).whenComplete(() {
        _pending.remove(key);
      });
    });
    final page = await request;
    _checkSession(key.session);
    return page;
  }

  @override
  Future<List<CatalogGenre>> fetchGenres() async =>
      await cache?.decode(
        'v1/genres',
        (j) => [
          for (final g in j['items'] as List)
            CacheSnapshots.decodeGenre(g as Map<String, dynamic>),
        ],
      ) ??
      await _refreshGenres();

  Future<List<CatalogGenre>> _refreshGenres() async {
    final generation = cache?.generation;
    final result = JavbusParser.genres(
      await _readPage(Uri.parse('$javbusOrigin/genre')),
    );
    await cache?.writeJson('v1/genres', {
      'items': result.map(CacheSnapshots.genre).toList(),
    }, generation: generation);
    return result;
  }

  @override
  Future<ContentPage?> cachedFeed(
    FeedQuery query,
    int page, {
    Uri? pageUrl,
  }) async {
    final session = _session;
    final saved = await cache?.decode(
      feedCacheKey(_owner, query, page, pageUrl),
      CacheSnapshots.decodePage,
    );
    return session == _session ? saved : null;
  }

  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) async {
    if (!movie.isRemoteMovie) throw const CatalogFailure('内容标识无效');
    if (_missingControls[movie] == true) {
      _missingControls[movie] = null;
      throw const CatalogFailure('未能读取影片资源参数，请重试');
    }
    var uri = movie.movieInfo?.resourcesUri;
    // Missing parameters must not prevent reading the rest of the detail.
    uri ??= (await refreshDetail(movie.id))?.movieInfo?.resourcesUri;
    final referer = Uri.tryParse(movie.pageUrl ?? '');
    if (uri == null ||
        !JavbusClient.isSiteUri(uri) ||
        uri.path != '/ajax/uncledatoolsbyajax.php' ||
        uri.queryParameters['uc'] != '0' ||
        referer == null ||
        JavbusParser.movieId(referer) != movie.id) {
      throw const CatalogFailure('未能读取影片资源参数，请重试');
    }
    final request = uri.replace(
      queryParameters: {
        ...uri.queryParameters,
        'floor': '${Random().nextInt(1000) + 1}',
      },
    );
    final response = await client.get(request, referer: referer);
    if (response.uri != request) throw const CatalogFailure('网站返回了其他资源页面，请重试');
    return JavbusParser.resources(response);
  }

  void _keep(CatalogItem item) {
    final resourceTags = item.resourceTags.isNotEmpty
        ? item.resourceTags
        : _recent[item.id]?.resourceTags ?? const <String>[];
    final favoritePageUrl =
        item.favoritePageUrl ?? _recent[item.id]?.favoritePageUrl;
    _recent.remove(item.id);
    // Keep summaries only: an actress profile must not retain entire work pages.
    _recent[item.id] =
        item.movieInfo == null &&
            item.actressInfo == null &&
            item.favoritePageUrl == favoritePageUrl
        ? item
        : CatalogItem(
            id: item.id,
            kind: item.kind,
            title: item.title,
            subtitle: item.subtitle,
            releaseDate: item.releaseDate,
            movieCode: item.movieCode,
            resourceTags: resourceTags,
            body: '',

            pageUrl: item.pageUrl,
            coverUrl: item.coverUrl,
            favoritePageUrl: favoritePageUrl,
          );
    while (_recent.length > 128) {
      _recent.remove(_recent.keys.first);
    }
  }

  void _keepDetail(CatalogItem item) {
    _keep(item);
    for (final actor in item.movieInfo?.actresses ?? const <CatalogItem>[]) {
      _keep(actor);
    }
    for (final movie
        in item.actressInfo?.firstWorks?.items ?? const <CatalogItem>[]) {
      _keep(movie);
    }
  }

  @override
  CatalogItem? find(String id) => forum?.find(id) ?? _recent[id];

  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async {
    final generation = cache?.generation;
    final key = feedCacheKey(_owner, query, page, pageUrl);
    if (query.kind == ContentKind.post && forum != null) {
      late final ContentPage result;
      try {
        result = await forum!.fetch(query, page, pageUrl: pageUrl);
      } on CatalogAccessFailure {
        await cache?.remove(key);
        rethrow;
      }
      await cache?.writeJson(
        key,
        CacheSnapshots.page(result),
        generation: generation,
      );
      return result;
    }
    if (query.kind == ContentKind.post) {
      throw const CatalogFailure('论坛服务暂不可用');
    }
    final directory = query.kind == ContentKind.actress;
    final keyword = query.keyword.trim();
    final filter = query.filter;
    final filtered = filter == null ? null : JavbusParser.taxonomyUri(filter);
    if ((filter != null && filtered == null) ||
        (directory && filter != null) ||
        (filter != null && keyword.isNotEmpty)) {
      throw const CatalogFailure('当前筛选条件不可用');
    }
    final uri =
        pageUrl ??
        (page == 0
            ? directory
                  ? Uri.parse(
                      keyword.isEmpty
                          ? '$javbusOrigin/actresses'
                          : '$javbusOrigin/searchstar/${Uri.encodeComponent(keyword)}',
                    )
                  : filtered ??
                        (keyword.isEmpty
                            ? Uri.parse('$javbusOrigin/')
                            : Uri.parse(
                                '$javbusOrigin/search/${Uri.encodeComponent(keyword.replaceAll(' ', '+'))}&type=&parent=ce',
                              ))
            : throw const CatalogFailure('缺少下一页信息，请刷新后重试'));
    if (directory
        ? !JavbusParser.matchesActressList(uri, keyword: keyword)
        : !JavbusParser.matchesMoviePath(
            uri,
            search: keyword.isNotEmpty,
            filter: filter,
          )) {
      throw const CatalogFailure('分页地址与当前列表不匹配，请刷新后重试');
    }
    final session = _session;
    final response = await _readPage(
      uri,
      range: directory ? null : query.movieRange,
    );
    try {
      await observePage?.call(response);
    } on Object {
      // Alias persistence must not prevent reading the movie list.
    }
    _checkSession(session);
    final result = directory
        ? JavbusParser.actresses(response, page, keyword: keyword)
        : JavbusParser.listing(
            response,
            page,
            search: keyword.isNotEmpty,
            filter: filter,
            allowEmpty: filter != null,
          );
    for (final item in result.items) {
      _keep(item);
    }
    await cache?.writeJson(
      key,
      CacheSnapshots.page(result),
      generation: generation,
    );
    return result;
  }

  @override
  Future<CatalogItem?> load(String id) async {
    if (isRemoteCatalogId(id)) {
      final session = _session;
      final saved = await cache?.decode(
        'v1/detail/$id',
        CacheSnapshots.decodeItem,
      );
      _checkSession(session);
      if (saved != null && saved.id == id) {
        if (saved.kind == ContentKind.movie &&
            saved.movieInfo?.relatedMovies == null) {
          try {
            return await refreshDetail(id);
          } on CatalogNetworkFailure {
            // Enrich legacy snapshots once online; keep their stable data offline.
          }
        }
        _keepDetail(saved);
        return saved;
      }
    }
    return refreshDetail(id);
  }

  @override
  Future<CatalogItem?> refreshDetail(
    String id, {
    bool includeActorWorks = true,
  }) async {
    final generation = cache?.generation;
    final owner = _owner;
    if (id.startsWith('javbus:post:') && forum != null) {
      return (await forum!.thread(id)).item;
    }
    if (!isRemoteCatalogId(id)) return null;
    final actress = id.startsWith('javbus:actress:');
    final uri = actress
        ? JavbusParser.taxonomyUri(id)
        : Uri.tryParse('$javbusOrigin/${id.substring('javbus:movie:'.length)}');
    if (uri == null ||
        (actress ? JavbusParser.actressId(uri) : JavbusParser.movieId(uri)) !=
            id) {
      throw const CatalogFailure('内容标识无效');
    }
    final session = _session;
    final saved = actress ? null : await summary(id);
    _checkSession(session);
    final range = selectedRange?.call() ?? MovieRange.busDefault;
    final page = await _readPage(uri, range: actress ? range : null);
    final item = actress
        ? JavbusParser.actressDetail(page, id, worksRange: range)
        : JavbusParser.detail(
            page,
            id,
            posterUrl: saved?.coverUrl,
            resourceTags: saved?.resourceTags ?? const [],
          );
    if (!actress && item.movieInfo?.resourcesUri == null) {
      _missingControls[item] = true;
    }
    _keepDetail(item);
    final disk = cache;
    if (disk != null) {
      final works = item.actressInfo?.firstWorks;
      // Enqueue both snapshots before waiting so they share an index flush.
      await Future.wait([
        disk.writeJson(
          'v1/detail/$id',
          CacheSnapshots.item(item),
          generation: generation,
        ),
        if (works != null)
          disk.writeJson(
            feedCacheKey(
              owner,
              FeedQuery(ContentKind.movie, filter: id, movieRange: range),
              0,
              null,
            ),
            CacheSnapshots.page(works),
            generation: generation,
          ),
      ]);
    }
    return item;
  }

  @override
  Future<CatalogItem?> summary(String id) async =>
      (await summaries([id])).firstOrNull;

  @override
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  }) async {
    final selected = ids.toList();
    if (selected.isEmpty) return [];
    final session = _session;
    final recentItems = {for (final id in selected) id: ?find(id)};
    final missing = [
      for (final id in selected)
        if (isRemoteContentId(id) &&
            (recentItems[id]?.needsPostSummary ?? true))
          'catalog-summary/$id',
    ];
    final saved = missing.isEmpty
        ? const <String, String>{}
        : await store.readRecords(missing);
    if (session != _session) return [];
    final result = <CatalogItem>[];
    for (final id in selected) {
      final recent = recentItems[id];
      if (recent != null && !saved.containsKey('catalog-summary/$id')) {
        result.add(recent);
        continue;
      }
      if (!isRemoteContentId(id)) continue;
      final post = id.startsWith('javbus:post:');
      final actress = id.startsWith('javbus:actress:');
      final kind = post
          ? ContentKind.post
          : actress
          ? ContentKind.actress
          : ContentKind.movie;
      String? identity(Uri uri) => post
          ? JavbusForumParser.postId(uri)
          : actress
          ? JavbusParser.actressId(uri)
          : JavbusParser.movieId(uri);
      try {
        final raw = saved['catalog-summary/$id'];
        if (raw != null) {
          final previous = decoded?.lookup(id, session, raw);
          if (previous != null) {
            result.add(recent?.withPostFallback(previous) ?? previous);
            continue;
          }
          final json = jsonDecode(raw) as Map<String, dynamic>;
          final uri = Uri.parse(json['page'] as String);
          if (identity(uri) == id) {
            final cached = CatalogItem(
              id: id,
              kind: kind,
              title: json['title'] as String,
              subtitle: json['subtitle'] as String,
              releaseDate: json['releaseDate'] as String?,
              movieCode: json['movieCode'] as String?,
              resourceTags:
                  (json['resourceTags'] as List?)
                      ?.whereType<String>()
                      .where((tag) => tag == '高清' || tag == '字幕')
                      .toList() ??
                  const [],
              body: '',

              pageUrl: uri.toString(),
              coverUrl: json['cover'] as String?,
              board: post
                  ? JavbusForumParser.board(json['board']?.toString())
                  : null,
              authorId:
                  post &&
                      RegExp(r'^[1-9]\d*$')
                          .hasMatch(json['authorId']?.toString() ?? '')
                  ? json['authorId'].toString()
                  : null,
              authorAvatarUrl: post
                  ? JavbusForumParser.mediaUri(
                      uri,
                      json['authorAvatarUrl'] as String?,
                    )?.toString()
                  : null,
              tags: [
                if (post)
                  if (JavbusForumParser.viewCount(json['views'] as String?)
                      case final views?)
                    '浏览 $views',
              ],
            );
            // Only remember the validated local record, never a live byline.
            decoded?.remember(cached, session, raw);
            result.add(recent?.withPostFallback(cached) ?? cached);
            continue;
          }
        }
      } on Object {
        /* A damaged record falls back to a safe local label. */
      }
      if (recent != null) {
        result.add(recent);
        continue;
      }
      final uri = post
          ? JavbusForumParser.threadUri(id)
          : actress
          ? JavbusParser.taxonomyUri(id)
          : Uri.tryParse(
              '$javbusOrigin/${id.substring('javbus:movie:'.length)}',
            );
      if (uri != null && identity(uri) == id) {
        result.add(
          CatalogItem(
            id: id,
            kind: kind,
            title: post ? '帖子 ${id.split(':').last}' : id.split(':').last,
            subtitle: '本地摘要不可用，点击重新加载',
            body: '',

            pageUrl: uri.toString(),
          ),
        );
      }
    }
    return result;
  }
}
