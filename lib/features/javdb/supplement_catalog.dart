import 'dart:convert';

import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/catalog.dart';
import '../../shared/data/movie_resources.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/local_store.dart';
import '../../shared/data/favorite_order.dart';
import 'javdb_models.dart';
import 'supplement_session.dart';
import 'discovery_filter.dart';
import 'browse_filter.dart';
import 'actor_browse.dart';
import 'weekly_recommendations.dart';

/// Routes supplementary identities into the existing catalog presentation.
class SupplementCatalog implements CatalogRepository, CatalogSnapshots {
  SupplementCatalog(this.base, this.session, this.store, {this.cache}) {
    session.addListener(_changed);
  }
  final CatalogRepository base;
  final SupplementSession session;
  final LocalStore store;
  final DiskCache? cache;
  final _recent = <String, CatalogItem>{};
  final _reviews = <String, Map<String, dynamic>?>{};
  final _recommendationPeriods = <int, RecommendationPeriod>{};
  int _revision = -1;

  void _changed() {
    if (_revision != session.revision || !session.available) {
      _recent.clear();
      _reviews.clear();
      _recommendationPeriods.clear();
      _revision = session.revision;
    }
  }

  void dispose() => session.removeListener(_changed);

  String get owner {
    if (!session.available || session.owner == null) {
      throw const CatalogAccessFailure('当前内容暂不可用');
    }
    return session.owner!;
  }

  static const _removed = CatalogFailure(
    '动漫内容已移除',
    kind: CatalogFailureKind.unavailable,
  );
  void _checkQuery(FeedQuery query) {
    final filter = query.filter ?? '';
    if (query.movieSource == MovieSource.anime ||
        filter == 'javdb:search:4' ||
        isRemovedOnlineScope(filter)) {
      throw _removed;
    }
    if (filter.startsWith('javdb:browse:')) {
      try {
        BrowseFilter.parse(filter);
      } on Object {
        throw const CatalogFailure('筛选条件已失效，请重置后重试');
      }
    }
  }

  ContentPage _supportedPage(ContentPage page) => ContentPage(
    page.items.where((item) => !isRemovedOnlineContent(item)).toList(),
    page.nextPage,
    nextUrl: page.nextUrl,
  );
  static void _checkItem(CatalogItem item) {
    if (isRemovedOnlineContent(item)) throw _removed;
  }

  Future<void> _checkDetail(String id) async {
    if (isRemovedOnlineScope(id)) throw _removed;
    final known = await summary(id);
    if (known != null) _checkItem(known);
  }

  bool _extra(FeedQuery q) =>
      q.kind == ContentKind.movie &&
      (q.movieSource != MovieSource.regular ||
          q.filter?.startsWith('javdb:') == true);

  String _detailKey(String id) =>
      '${id.startsWith('javdb:actress:') ? 'v3' : 'v1'}/supplement/$owner/detail/$id';

  Future<List<BrowseTagGroup>> fetchBrowseTags(int zone) async {
    if (!const [0, 3].contains(zone)) throw const CatalogFailure('分区无效');
    return BrowseTagGroup.parse(
      await session.read((api) => api.tags(zone: JavdbZone.values[zone])),
    );
  }

  RecommendationPeriod? recommendationPeriod(int id) =>
      _recommendationPeriods[id];

  void _rememberPeriods(Iterable<RecommendationPeriod> periods) {
    for (final period in periods) {
      _recommendationPeriods.remove(period.id);
      _recommendationPeriods[period.id] = period;
    }
    while (_recommendationPeriods.length > 128) {
      _recommendationPeriods.remove(_recommendationPeriods.keys.first);
    }
  }

  Future<RecommendationPeriodsPage> fetchRecommendationPeriods({
    int page = 1,
  }) async {
    final account = owner, ticket = session.revision;
    const limit = 3;
    final raw = await session.read(
      (api) => api.recommendationPeriods(page: page, limit: limit),
    );
    if (account != owner || ticket != session.revision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    final result = RecommendationPeriodsPage.parse(
      raw,
      page: page,
      limit: limit,
    );
    _rememberPeriods(result.items);
    return result;
  }

  String _recommendationKey(String account, int period) =>
      'v1/supplement/$account/recommendations/$period';

  Future<WeeklyRecommendations?> cachedRecommendations(int period) async {
    final account = owner, ticket = session.revision;
    final result = await cache?.decode(
      _recommendationKey(account, period),
      WeeklyRecommendations.decode,
    );
    if (account != owner || ticket != session.revision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    if (result != null) {
      if (period != -1 && result.period != period) return null;
      if (result.issue case final issue?) _rememberPeriods([issue]);
      for (final item in result.items) {
        _keep(item);
      }
    }
    return result;
  }

  Future<WeeklyRecommendations> fetchRecommendations(int period) async {
    final account = owner,
        ticket = session.revision,
        generation = cache?.generation;
    void check() {
      if (account != owner || ticket != session.revision) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
    }

    final raw = await session.read(
      (api) => api.weeklyRecommendations(period: period),
    );
    check();
    final actual = int.tryParse('${raw['period']}');
    if (actual == null || actual < 1 || (period != -1 && actual != period)) {
      throw const CatalogFailure('推荐期次不匹配，请重试');
    }
    final rows = javdbItems(raw, 'movies');
    final items = <CatalogItem>[];
    final seen = <String>{};
    for (final row in rows) {
      final id = javdbResourceId('${row['id']}');
      if (!seen.add(id)) continue;
      var type = row['type'];
      if (type == null) {
        final detail = await session.read((api) => api.movie(id));
        check();
        if ('${detail['id']}' != id ||
            normalizeJavdbNumber('${detail['number']}') !=
                normalizeJavdbNumber('${row['number']}')) {
          throw const CatalogFailure('推荐影片资料不匹配，请重试');
        }
        type = detail['type'];
      }
      if (type is! int || !const [0, 1, 2, 3, 4].contains(type)) {
        throw const CatalogFailure('推荐影片范围未确认，请重试');
      }
      // Do not introduce uncensored/western/anime sections through curation.
      if (!const [0, 3].contains(type)) continue;
      final item = movie({...row, 'type': type}, fc2Only: false);
      if (!isRemovedOnlineContent(item)) items.add(item);
    }
    if (!_recommendationPeriods.containsKey(actual)) {
      try {
        await fetchRecommendationPeriods();
      } on CatalogAccessFailure {
        rethrow;
      } catch (_) {
        /* A missing date falls back to the verified issue number. */
      }
    }
    check();
    final result = WeeklyRecommendations(
      actual,
      items,
      issue: _recommendationPeriods[actual],
    );
    for (final item in items) {
      _keep(item);
    }
    await cache?.writeJson(
      _recommendationKey(account, period),
      result.snapshot(),
      generation: generation,
    );
    check();
    return result;
  }

  String _actorBrowseKey(String account, ActorBrowseMode mode) =>
      'v1/supplement/$account/actors/${mode.name}';

  Future<ActorBrowseData?> cachedActorBrowse(ActorBrowseMode mode) async {
    if (mode == ActorBrowseMode.directory) {
      throw ArgumentError('The actor directory uses the original feed');
    }
    final account = owner, ticket = session.revision;
    final result = await cache?.decode(
      _actorBrowseKey(account, mode),
      ActorBrowseData.decode,
    );
    if (account != owner || ticket != session.revision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    return result;
  }

  Future<ActorBrowseData> fetchActorBrowse(ActorBrowseMode mode) async {
    if (mode == ActorBrowseMode.directory) {
      throw ArgumentError('The actor directory uses the original feed');
    }
    final account = owner, ticket = session.revision;
    final generation = cache?.generation;
    final raw = await session.read(
      (api) => mode == ActorBrowseMode.monthly
          ? api.actorRankings()
          : api.actorRecommendations(),
    );
    if (account != owner || ticket != session.revision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    List<CatalogItem> actors(String key) {
      // One stable identity per group; a repeated actor in another group stays.
      final result = <String, CatalogItem>{};
      for (final row in javdbItems(raw, key)) {
        final item = actor(row, zone: 0);
        result.putIfAbsent(item.id, () => item);
      }
      return result.values.toList();
    }

    final result = ActorBrowseData({
      if (mode == ActorBrowseMode.monthly)
        ActorGroup.monthly: actors('actors')
      else
        for (final group in ActorGroup.values) group: actors(group.apiKey),
    });
    for (final group in result.groups.values) {
      for (final item in group) {
        _keep(item);
      }
    }
    await cache?.writeJson(
      _actorBrowseKey(account, mode),
      result.snapshot(),
      generation: generation,
    );
    if (account != owner || ticket != session.revision) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    return result;
  }

  void _keep(CatalogItem item) {
    if (isRemovedOnlineContent(item)) return;
    _recent.remove(item.id);
    _recent[item.id] = item;
    while (_recent.length > 128) {
      _reviews.remove(_recent.keys.first);
      _recent.remove(_recent.keys.first);
    }
  }

  @override
  CatalogItem? find(String id) => isSupplementCatalogId(id)
      ? session.available
            ? _recent[id]
            : null
      : base.find(id);

  @override
  Future<ContentPage?> cachedFeed(FeedQuery q, int page, {Uri? pageUrl}) async {
    _checkQuery(q);
    if (q.filter?.startsWith('javdb:recommendations:') == true) {
      if (page > 0) return const ContentPage([], null);
      final filter = DiscoveryFilter.parse(q.filter!);
      final saved = await cachedRecommendations(filter.recommendationPeriod);
      return saved == null ? null : ContentPage(saved.items, null);
    }
    if (!_extra(q)) {
      return base is CatalogSnapshots
          ? (base as CatalogSnapshots).cachedFeed(q, page, pageUrl: pageUrl)
          : null;
    }
    final saved = await cache?.decode(
      feedCacheKey(owner, q, page, null),
      CacheSnapshots.decodePage,
    );
    return saved == null ? null : _supportedPage(saved);
  }

  @override
  Future<ContentPage> fetch(FeedQuery q, int page, {Uri? pageUrl}) async {
    _checkQuery(q);
    if (!_extra(q)) return base.fetch(q, page, pageUrl: pageUrl);
    if (page < 0 || pageUrl != null) throw const CatalogFailure('分页地址无效');
    final account = owner;
    if (q.filter?.startsWith('javdb:recommendations:') == true) {
      final filter = DiscoveryFilter.parse(q.filter!);
      if (page > 0) return const ContentPage([], null);
      final result = await fetchRecommendations(filter.recommendationPeriod);
      return ContentPage(result.items, null);
    }
    if (q.filter?.startsWith('javdb:ranking:') == true) {
      return _ranking(q, page, account);
    }
    final generation = cache?.generation;
    final int? searchZone;
    if (q.filter?.startsWith('javdb:search:') == true) {
      searchZone = int.tryParse(q.filter!.substring('javdb:search:'.length));
      if (!const [0, 3].contains(searchZone) || q.keyword.trim().isEmpty) {
        throw const CatalogFailure('搜索范围无效');
      }
    } else {
      searchZone = null;
    }
    final BrowseFilter? browse;
    try {
      browse = q.filter?.startsWith('javdb:browse:') == true
          ? BrowseFilter.parse(q.filter!)
          : null;
    } on Object {
      throw const CatalogFailure('筛选条件无效，请重置后重试');
    }
    final data = await session.read((api) {
      if (browse != null) {
        final entity = browse.entity;
        if (entity != null) {
          return api.entityMovies(
            switch (entity.kind) {
              'actor' => JavdbEntity.actor,
              'series' => JavdbEntity.series,
              _ => JavdbEntity.maker,
            },
            entity.id,
            zone: browse.apiZone,
            flags: browse.flags,
            tags: browse.tags.keys.toList(),
            sort: browse.apiSort,
            ascending: browse.ascending,
            page: page + 1,
          );
        }
        return api.browse(
          zone: browse.apiZone,
          flags: browse.flags,
          tags: browse.tags.keys.toList(),
          year: browse.year,
          month: browse.month,
          sort: browse.apiSort,
          ascending: browse.ascending,
          page: page + 1,
        );
      }
      final filter = q.filter;
      final flags = q.movieRange == MovieRange.magnet ? ['m'] : <String>[];
      if (searchZone != null) {
        return api.search(
          q.keyword,
          zone: JavdbZone.values[searchZone],
          page: page + 1,
          filter: flags.isEmpty ? null : 'magnets',
        );
      }
      if (filter != null) {
        final parts = filter.split(':');
        if ((parts.length != 3 && parts.length != 4) ||
            parts.first != 'javdb') {
          throw const CatalogFailure('筛选条件无效');
        }
        final zone = parts.length == 3
            ? JavdbZone.fc2
            : switch (parts[3]) {
                '0' => JavdbZone.censored,
                '1' => JavdbZone.uncensored,
                '2' => JavdbZone.western,
                '3' => JavdbZone.fc2,
                _ => throw const CatalogFailure('筛选条件无效'),
              };
        if (parts[1] == 'genre') {
          return api.browse(
            zone: zone,
            tags: [parts[2]],
            flags: flags,
            page: page + 1,
          );
        }
        final entity = switch (parts[1]) {
          'actress' => JavdbEntity.actor,
          'maker' => JavdbEntity.maker,
          'series' => JavdbEntity.series,
          'director' => JavdbEntity.director,
          _ => throw const CatalogFailure('筛选条件无效'),
        };
        return api.entityMovies(
          entity,
          parts[2],
          zone: zone,
          flags: flags,
          page: page + 1,
        );
      }
      return q.keyword.trim().isEmpty
          ? api.browse(zone: JavdbZone.fc2, flags: flags, page: page + 1)
          : api.search(
              q.keyword,
              zone: JavdbZone.fc2,
              page: page + 1,
              filter: flags.isEmpty ? null : 'magnets',
            );
    });
    if (account != owner) throw const CatalogAccessFailure('账号状态已变化');
    final rows = javdbItems(data, 'movies');
    if ((data['movies'] as List).any((row) => row == null)) {
      throw const CatalogFailure('影片列表格式异常，请刷新重试');
    }
    final current = int.tryParse('${data['current_page']}');
    if (rows.isNotEmpty && current != null && current != page + 1) {
      throw const CatalogFailure('分页结果不匹配，请刷新后重试');
    }
    final fc2Only = searchZone != null
        ? searchZone == 3
        : browse != null
        ? browse.zone == 3
        : q.filter?.split(':').length != 4 || q.filter!.endsWith(':3');
    final zoneHint = searchZone ?? browse?.zone;
    if (zoneHint != null &&
        rows.any(
          (row) =>
              (row['type'] != null && row['type'] != zoneHint) ||
              normalizeJavdbNumber('${row['number']}').startsWith('FC2-') !=
                  (zoneHint == 3),
        )) {
      throw const CatalogFailure('影片范围与当前分区不符，请刷新重试');
    }
    final items = rows
        .map((row) => movie(row, fc2Only: fc2Only, zoneHint: zoneHint))
        .where((item) => !isRemovedOnlineContent(item))
        .toList();
    for (final item in items) {
      _keep(item);
    }
    // The API supplies no reliable total; finish only on a confirmed empty page.
    final result = ContentPage(items, rows.isEmpty ? null : page + 1);
    await cache?.writeJson(
      feedCacheKey(account, q, page, null),
      CacheSnapshots.page(result),
      generation: generation,
    );
    return result;
  }

  @override
  Future<CatalogItem?> load(String id) async {
    if (!isSupplementCatalogId(id)) return base.load(id);
    await _checkDetail(id);
    final saved = await cache?.decode(
      _detailKey(id),
      CacheSnapshots.decodeItem,
    );
    if (saved != null && saved.id == id) {
      _checkItem(saved);
      // Older snapshots without a partition must be checked against the site;
      // never reopen an unclassified old animation as a regular film.
      if (saved.kind == ContentKind.movie &&
          saved.movieSource == null &&
          saved.resolvedMovieSource != MovieSource.fc2) {
        return refreshDetail(id);
      }
      _keep(saved);
      return saved;
    }
    return refreshDetail(id);
  }

  Future<ContentPage> _ranking(FeedQuery q, int page, String account) async {
    final DiscoveryFilter filter;
    try {
      filter = DiscoveryFilter.parse(q.filter!);
    } on Object {
      throw const CatalogFailure('榜单筛选无效，请重置后重试');
    }
    final top = filter.kind == DiscoveryKind.top250;
    if ((!top && page > 0) || (top && page * 20 >= 250)) {
      return const ContentPage([], null);
    }
    final generation = cache?.generation;
    final limit = top && page == 12 ? 10 : 20;
    final data = await session.read(
      (api) => switch (filter.kind) {
        DiscoveryKind.movies => api.movieRankings(
          zone: filter.zone!,
          period: filter.period,
        ),
        DiscoveryKind.playback => api.playbackRankings(
          zone: JavdbZone.censored,
          period: filter.period,
        ),
        DiscoveryKind.top250 => api.top250(
          zone: filter.zone,
          year: filter.year,
          page: page + 1,
          limit: limit,
          startRank: page * 20 + 1,
        ),
        DiscoveryKind.recommendations => throw const CatalogFailure('榜单筛选无效'),
      },
    );
    if (account != owner) throw const CatalogAccessFailure('账号状态已变化');
    final current = int.tryParse('${data['current_page']}');
    if (top && current != null && current != page + 1) {
      throw const CatalogFailure('榜单分页不匹配，请刷新后重试');
    }
    final rows = javdbItems(data, 'movies');
    if (filter.kind != DiscoveryKind.playback &&
        filter.year == null &&
        filter.zone != null &&
        rows.any(
          (row) =>
              normalizeJavdbNumber('${row['number']}').startsWith('FC2-') !=
                  (filter.zone == JavdbZone.fc2) ||
              (row['type'] != null && row['type'] != filter.zone!.index),
        )) {
      throw const CatalogFailure('榜单范围与所选条件不符，请切换条件重试');
    }
    final items = rows
        .take(top ? limit : rows.length)
        .map((row) => movie(row, fc2Only: false))
        .where((item) => !isRemovedOnlineContent(item))
        .toList();
    for (final item in items) {
      _keep(item);
    }
    final result = ContentPage(
      items,
      top && rows.isNotEmpty && page < 12 && data['has_more'] != false
          ? page + 1
          : null,
    );
    await cache?.writeJson(
      feedCacheKey(account, q, page, null),
      CacheSnapshots.page(result),
      generation: generation,
    );
    return result;
  }

  @override
  Future<CatalogItem?> refreshDetail(String id) async {
    if (!isSupplementCatalogId(id)) {
      return base is CatalogSnapshots
          ? (base as CatalogSnapshots).refreshDetail(id)
          : base.load(id);
    }
    await _checkDetail(id);
    final account = owner, generation = cache?.generation;
    final key = _detailKey(id);
    final internal = javdbResourceId(id.split(':')[2]);
    final CatalogItem item;
    if (id.startsWith('javdb:actress:')) {
      final data = await session.read(
        (api) => api.entity(JavdbEntity.actor, internal),
      );
      final raw = javdbObject(data['actor'] ?? data);
      if ('${raw['id']}' != internal) throw const CatalogFailure('演员资料不匹配');
      ContentPage? works;
      CatalogFailure? worksError;
      try {
        works = await fetch(FeedQuery(ContentKind.movie, filter: id), 0);
      } on CatalogAccessFailure {
        rethrow;
      } on CatalogFailure catch (failure) {
        worksError = failure;
      }
      item = actor(
        raw,
        workMetadata: data,
        works: works,
        worksError: worksError,
        zone: id.split(':').length == 4 ? int.parse(id.split(':')[3]) : 3,
      );
    } else {
      final raw = await session.read((api) => api.movie(internal));
      if ('${raw['id']}' != internal) throw const CatalogFailure('影片资料不匹配');
      item = movie(raw, detail: true, fc2Only: false);
      _checkItem(item);
      _reviews[id] = raw['review'] == null ? null : javdbObject(raw['review']);
    }
    if (account != owner) throw const CatalogAccessFailure('账号状态已变化');
    _checkItem(item);
    _keep(item);
    await cache?.writeJson(
      key,
      CacheSnapshots.item(item),
      generation: generation,
    );
    return item;
  }

  Future<Map<String, dynamic>?> review(String id, {bool fresh = false}) async {
    await _checkDetail(id);
    final account = owner;
    if (!fresh && _reviews.containsKey(id)) return _reviews[id];
    final raw = await session.read(
      (api) => api.movie(javdbResourceId(id.split(':').last)),
    );
    if (account != owner || '${raw['id']}' != id.split(':').last) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    _checkItem(movie(raw, fc2Only: false));
    return _reviews[id] = raw['review'] == null
        ? null
        : javdbObject(raw['review']);
  }

  Future<void> setWanted(CatalogItem item, bool selected) async {
    _checkItem(item);
    final account = owner;
    final before = await review(item.id, fresh: true);
    if (account != owner) throw const CatalogAccessFailure('账号状态已变化');
    final wasSelected = before?['status'] == 'want_watch';
    if (before != null &&
        (!wasSelected ||
            '${before['content'] ?? ''}'.isNotEmpty ||
            (num.tryParse('${before['score']}') ?? 0) > 0)) {
      throw const CatalogFailure('影片已有观看记录或评价，请保留原记录');
    }
    if (wasSelected != selected) {
      try {
        await session.read(
          (api) => selected
              ? api.markMovie(
                  item.id.split(':').last,
                  JavdbWatchStatus.wantWatch,
                )
              : api.deleteReview(item.id.split(':').last, '${before!['id']}'),
        );
      } on CatalogFailure catch (failure) {
        if (failure is CatalogAccessFailure) rethrow;
        // An uncertain reply, including malformed/HTTP errors, is checked
        // once through a read; the write itself is never replayed.
      }
      final after = await review(item.id, fresh: true);
      if ((after?['status'] == 'want_watch') != selected) {
        throw const CatalogFailure('收藏状态尚未确认，请刷新详情核对');
      }
    }
    if (account != owner) throw const CatalogAccessFailure('账号状态已变化');
    await store.setFavorite(item.id, selected, owner: account, summary: item);
    if (!selected || !wasSelected) {
      await recordFavoriteAction(store, account, item.id, selected);
    }
  }

  static bool _actorSelected(Map<String, dynamic> data) {
    final value = data['has_collected'];
    if (value == true || value == 1) return true;
    if (value == false || value == 0) return false;
    throw const CatalogFailure('演员收藏状态未能确认');
  }

  Future<bool> actorSelected(String id) async {
    final internal = javdbActorCollectionId(id).split(':')[2];
    final account = owner;
    final data = await session.read(
      (api) => api.entity(JavdbEntity.actor, internal),
    );
    if (account != owner || '${javdbObject(data['actor'])['id']}' != internal) {
      throw const CatalogAccessFailure('演员资料或账号状态已变化');
    }
    return _actorSelected(data);
  }

  Future<void> setActorFavorite(CatalogItem item, bool selected) async {
    _checkItem(item);
    final id = javdbActorCollectionId(item.id), internal = id.split(':')[2];
    final account = owner, revision = session.revision;
    void check() {
      if (account != owner || revision != session.revision) {
        throw const CatalogAccessFailure('账号状态已变化');
      }
    }

    Future<Map<String, dynamic>> read() async {
      check();
      final data = await session.read(
        (api) => api.entity(JavdbEntity.actor, internal),
      );
      if (account != owner ||
          '${javdbObject(data['actor'])['id']}' != internal) {
        throw const CatalogAccessFailure('演员资料或账号状态已变化');
      }
      return data;
    }

    var data = await read();
    if (_actorSelected(data) != selected) {
      try {
        check();
        await session.read((api) => api.collectActor(internal, selected));
      } on CatalogFailure catch (failure) {
        if (failure is CatalogAccessFailure) rethrow;
        // Unknown writes are read back once, never replayed.
      }
      data = await read();
      if (_actorSelected(data) != selected) {
        throw const CatalogFailure('演员收藏状态尚未确认，请刷新后核对');
      }
    }
    check();
    final summary = actor(javdbObject(data['actor']), zone: 0);
    _keep(summary);
    await store.setFavorite(id, selected, owner: account, summary: summary);
  }

  @override
  Future<List<MovieResource>> fetchResources(CatalogItem item) async {
    if (!isSupplementCatalogId(item.id)) return base.fetchResources(item);
    _checkItem(item);
    await _checkDetail(item.id);
    final rows = await session.read(
      (api) => api.magnets(javdbResourceId(item.id.split(':').last)),
    );
    return uniqueMovieResources([
      for (final row in rows)
        MovieResource(
          name: _text(row['name']) ?? item.movieCode ?? item.title,
          magnet: javdbMagnet(row),
          size: _text(row['size']),
          date: _text(row['created_at']),
          tags: [
            if (row['hd'] == true || row['hd'] == 1) '高清',
            if (row['cnsub'] == true || row['cnsub'] == 1) '字幕',
          ],
        ),
    ]);
  }

  @override
  Future<CatalogItem?> summary(String id) async =>
      (await summaries([id])).firstOrNull;

  @override
  Future<List<CatalogItem>> summaries(Iterable<String> ids) async {
    final all = ids.toList();
    final normal = await base.summaries(
      all.where((id) => !isSupplementCatalogId(id)),
    );
    final extra = all.where(isSupplementCatalogId).toList();
    final result = {for (final item in normal) item.id: item};
    if (extra.isNotEmpty && session.available) {
      final revision = session.revision;
      final missing = <String>{};
      for (final id in extra) {
        if (_recent[id] case final recent?) {
          result[id] = recent;
          if (recent.kind == ContentKind.actress ||
              recent.movieSource != null ||
              recent.resolvedMovieSource == MovieSource.fc2) {
            continue;
          }
        }
        missing.add(id);
      }
      final records = missing.isEmpty
          ? const <String, String>{}
          : await store.readRecords(missing.map((id) => 'catalog-summary/$id'));
      if (!session.available || revision != session.revision) return normal;
      for (final id in missing) {
        try {
          final raw = records['catalog-summary/$id'];
          if (raw == null) continue;
          final j = jsonDecode(raw) as Map<String, dynamic>;
          final uri = Uri.parse(j['page'] as String);
          if (id.startsWith('javdb:actress:')) {
            final parts = id.split(':');
            if (uri.scheme != 'https' ||
                uri.host != 'javdb.com' ||
                uri.port != 443 ||
                uri.userInfo.isNotEmpty ||
                uri.path != '/actors/${parts[2]}') {
              continue;
            }
            result[id] = actor({
              'id': parts[2],
              'name': j['title'],
              'avatar_url': j['cover'],
            }, zone: parts.length == 4 ? int.parse(parts[3]) : 3);
            continue;
          }
          if (uri.scheme != 'https' ||
              uri.host != 'javdb.com' ||
              uri.path != '/v/${id.split(':').last}') {
            continue;
          }
          result[id] = CatalogItem(
            id: id,
            kind: ContentKind.movie,
            title: j['title'] as String,
            subtitle: j['subtitle'] as String,
            body: '',
            pageUrl: uri.toString(),
            coverUrl: _image(j['cover']),
            movieCode: j['movieCode'] as String?,
            movieSource: MovieSource.values
                .where((value) => value.name == j['movieSource'])
                .firstOrNull,
            releaseDate: j['releaseDate'] as String?,
            resourceTags: List<String>.from(j['resourceTags'] ?? []),
          );
        } on Object {
          /* A damaged summary is not a reason to request every row. */
        }
      }
    }
    return [for (final id in all) ?result[id]];
  }

  @override
  Future<List<CatalogGenre>> fetchGenres() => base.fetchGenres();
  @override
  Future<List<CatalogGenre>> refreshGenres() => base is CatalogSnapshots
      ? (base as CatalogSnapshots).refreshGenres()
      : base.fetchGenres();

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  static String? _image(Object? value) {
    final uri = Uri.tryParse(_text(value) ?? '');
    return uri != null &&
            uri.scheme == 'https' &&
            uri.port == 443 &&
            uri.userInfo.isEmpty &&
            const {'tp.mllsh.com', 'c0.jdbstatic.com'}.contains(uri.host)
        ? uri.toString()
        : null;
  }

  static String _id(Object? value) {
    if (value is! String || value.isEmpty) throw const CatalogFailure('内容标识无效');
    return javdbResourceId(value);
  }

  static CatalogItem movie(
    Map<String, dynamic> raw, {
    bool detail = false,
    bool fc2Only = true,
    int? zoneHint,
  }) {
    final internal = _id(raw['id']);
    final number = normalizeJavdbNumber(_text(raw['number']) ?? '');
    final fc2 = RegExp(r'^FC2-\d+$', caseSensitive: false).hasMatch(number);
    if (number.isEmpty ||
        (fc2Only && !fc2) ||
        (raw['type'] != null &&
            (fc2
                ? raw['type'] != 3
                : !const [0, 1, 2, 4].contains(raw['type'])))) {
      throw const CatalogFailure('影片范围不匹配');
    }
    final id = 'javdb:movie:$internal';
    final zone = fc2 ? 3 : raw['type'] as int? ?? zoneHint ?? 0;
    String scoped(String kind, String id) =>
        'javdb:$kind:${javdbResourceId(id)}${zone == 3 ? '' : ':$zone'}';
    final date = _text(raw['release_date']);
    final tags = [
      for (final t in raw['tags'] as List? ?? [])
        if (t is Map<String, dynamic> && _text(t['name']) != null)
          CatalogGenre(
            id: scoped('genre', '${t['id']}'),
            name: t['name'] as String,
          ),
    ];
    final related = <CatalogItem>[];
    final seen = {id};
    if (detail) {
      for (final row in raw['relative_movies'] as List? ?? []) {
        try {
          final item = movie(javdbObject(row), fc2Only: fc2, zoneHint: zone);
          if (!isRemovedOnlineContent(item) && seen.add(item.id)) {
            related.add(item);
          }
        } on Object {
          /* An optional bad recommendation cannot discard the film. */
        }
      }
    }
    final vendors = <String, CatalogVendor>{};
    for (final entry in {'maker': '制作商', 'series': '系列'}.entries) {
      if (_text(raw['${entry.key}_name']) case final name?) {
        if (_text(raw['${entry.key}_id']) case final key?) {
          vendors[entry.value] = CatalogVendor(
            id: scoped(entry.key, key),
            name: name,
          );
        }
      }
    }
    return CatalogItem(
      id: id,
      kind: ContentKind.movie,
      title: _text(raw['title']) ?? _text(raw['origin_title']) ?? number,
      subtitle: [number, ?date].join(' · '),
      body: '',
      pageUrl: 'https://javdb.com/v/$internal',
      coverUrl: _image(raw['thumb_url']) ?? _image(raw['cover_url']),
      movieCode: number,
      movieSource: fc2
          ? MovieSource.fc2
          : raw['type'] == null && zoneHint == null
          ? null
          : zone == 4
          ? MovieSource.anime
          : MovieSource.regular,
      releaseDate: date,
      tags: tags.map((t) => t.name).toList(),
      resourceTags: [if (raw['has_cnsub'] == true) '字幕'],
      movieInfo: !detail
          ? null
          : MovieInfo(
              fullCoverUrl: _image(raw['cover_url']),
              fields: {
                '识别码': number,
                '发行日期': ?date,
                if (raw['duration'] is num && (raw['duration'] as num) > 0)
                  '时长': '${raw['duration']} 分钟',
                for (final e in {
                  'director': '导演',
                  'maker': '制作商',
                  'publisher': '发行商',
                  'series': '系列',
                }.entries)
                  e.value: ?_text(raw['${e.key}_name']),
              },
              vendors: vendors,
              genres: tags,
              actresses: [
                for (final a in raw['actors'] as List? ?? [])
                  actor(javdbObject(a), zone: zone),
              ],
              images: [
                for (final i in raw['preview_images'] as List? ?? [])
                  if (i is Map<String, dynamic> &&
                      _image(i['thumb_url']) != null &&
                      _image(i['large_url']) != null)
                    MovieImage(
                      _image(i['thumb_url'])!,
                      _image(i['large_url'])!,
                    ),
              ],
              relatedMovies: related,
            ),
    );
  }

  static ActorWorkOptions actorWorkOptions(Map<String, dynamic> data) {
    int? count(Object? value) {
      final n = num.tryParse('$value');
      return n != null && n.isFinite && n >= 0 && n == n.roundToDouble()
          ? n.toInt()
          : null;
    }

    return ActorWorkOptions(
      flags: {
        for (final row
            in (data['filter_tags'] as List? ?? const []).whereType<Map>())
          if (BrowseFilter.actorFlagLabels.containsKey(row['id']) &&
              row['name'] is String &&
              (row['name'] as String).trim().isNotEmpty)
            row['id'] as String: row['name'] as String,
      },
      genres: [
        for (final row in (data['tags'] as List? ?? const []).whereType<Map>())
          if (row['id'] is String &&
              RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(row['id'] as String) &&
              row['name'] is String &&
              (row['name'] as String).trim().isNotEmpty)
            CatalogGenre(
              id: row['id'] as String,
              name: row['name'] as String,
              count: count(row['videos_count']),
            ),
      ],
    );
  }

  static CatalogItem actor(
    Map<String, dynamic> raw, {
    Map<String, dynamic>? workMetadata,
    ContentPage? works,
    CatalogFailure? worksError,
    int zone = 3,
  }) {
    final id = _id(raw['id']);
    String? value(Object? input) {
      final text = input is String
          ? input.trim()
          : input is num && input.isFinite
          ? input.toString()
          : null;
      return text == null ||
              const {
                '',
                'N/A',
                'NULL',
                '--',
                '-',
                '—',
                '0000-00-00',
                '未知',
                '不详',
                '不詳',
              }.contains(text.toUpperCase())
          ? null
          : text;
    }

    String? positive(String key, {String suffix = ''}) {
      final text = value(raw[key]);
      if (text == null) return null;
      final number = num.tryParse(
        suffix.isEmpty
            ? text
            : text.replaceFirst(
                RegExp(r'\s*(?:cm|公分|厘米)$', caseSensitive: false),
                '',
              ),
      );
      if (number == null) return text;
      if (!number.isFinite || number <= 0) return null;
      return '${number == number.roundToDouble() ? number.toInt() : number}$suffix';
    }

    final name = value(raw['name']) ?? value(raw['name_zht']) ?? '演员';
    final traditionalName = value(raw['name_zht']);
    final aliases = raw['other_name'] is List
        ? (raw['other_name'] as List)
              .whereType<String>()
              .map(value)
              .whereType<String>()
              .where((alias) => alias != name)
              .toSet()
              .join('、')
        : value(raw['other_name']);
    final count = num.tryParse(value(raw['videos_count']) ?? '');
    final fields = <String, String>{
      if (traditionalName != name) '繁体名': ?traditionalName,
      if (aliases != name) '别名': ?value(aliases),
      '生日': ?value(raw['birthday']),
      '年龄': ?positive('age'),
      '血型': ?value(raw['blood_type']),
      '出生地': ?value(raw['birthplace']),
      '身高': ?positive('height', suffix: 'cm'),
      '罩杯': ?value(raw['cup']),
      '胸围': ?positive('bust', suffix: 'cm'),
      '腰围': ?positive('waist', suffix: 'cm'),
      '臀围': ?positive('hips', suffix: 'cm'),
      'Twitter': ?value(raw['twitter_id']),
      'Instagram': ?value(raw['instagram_id']),
      if (count != null &&
          count.isFinite &&
          count >= 0 &&
          count == count.roundToDouble())
        '作品总数': '${count.toInt()}',
    };
    return CatalogItem(
      id: 'javdb:actress:$id${zone == 3 ? '' : ':$zone'}',
      kind: ContentKind.actress,
      title: name,
      subtitle: '',
      body: '',
      pageUrl: 'https://javdb.com/actors/$id',
      coverUrl: _image(raw['avatar_url']),
      actressInfo: ActressInfo(
        fields: fields,
        workOptions: zone == 0 && workMetadata != null
            ? actorWorkOptions(workMetadata)
            : null,
        firstWorks: works,
        worksError: worksError,
      ),
    );
  }
}
