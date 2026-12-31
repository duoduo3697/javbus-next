import 'dart:async';
import 'dart:convert';

import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/bounded_reads.dart';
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

part 'supplement_catalog_parser.dart';

// The film metadata stays usable when a write supersedes its review.
class _MovieRead {
  _MovieRead(this.response);
  final Future<Map<String, dynamic>> response;
  bool reviewCurrent = true;
}

/// Routes supplementary identities into the existing catalog presentation.
class SupplementCatalog implements CatalogRepository, CatalogSnapshots {
  SupplementCatalog(
    this.base,
    this.session,
    this.store, {
    this.cache,
    this.actorRange,
  }) {
    session.addListener(_changed);
  }
  final CatalogRepository base;
  final SupplementSession session;
  final LocalStore store;
  final DiskCache? cache;
  final MovieRange Function(bool fc2)? actorRange;
  final _recent = <String, CatalogItem>{};
  // movieSource.regular alone cannot distinguish site types 0, 1 and 2.
  // Only a verified detail in this session can supply the exact type.
  final _detailTypes = <String, (String, int)>{};
  final _movieReads = <((String?, int), String), _MovieRead>{};

  _MovieRead _readMovie(String id, {bool fresh = false}) {
    final ticket = _session;
    final key = (ticket, id);
    final pending = _movieReads[key];
    if (pending != null) {
      if (!fresh) return pending;
      // Both checks around a write need their own network response.
      pending.reviewCurrent = false;
    }
    late final _MovieRead read;
    read = _MovieRead(
      session
          .read((api) => api.movie(id))
          .then((raw) {
            _requireCurrent(ticket);
            return raw;
          })
          .whenComplete(() {
            if (identical(_movieReads[key], read)) _movieReads.remove(key);
          }),
    );
    return _movieReads[key] = read;
  }

  Future<Map<String, dynamic>> classifyMovie(String id) =>
      _readMovie(id).response;

  final _reviews = <String, Map<String, dynamic>?>{};
  ({String id, bool selected, int revision})? _actorStatus;
  int _actorGeneration = 0;
  void invalidateActorStatus() {
    _actorGeneration++;
    _actorStatus = null;
  }

  final _recommendationPeriods = <int, RecommendationPeriod>{};
  (String?, int) get _session => (session.owner, session.revision);
  (String?, int)? _lastSession;

  void _requireCurrent((String?, int) ticket) {
    if (!session.available || ticket != _session) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
  }

  void _changed() {
    if (_lastSession != _session || !session.available) {
      _recent.clear();
      _reviews.clear();
      _detailTypes.clear();
      invalidateActorStatus();
      _recommendationPeriods.clear();
      _firstPeriods = null;
      _periodRequest = null;
      _lastSession = _session;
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

  ({RecommendationPeriodsPage page, Stopwatch age})? _firstPeriods;
  Future<RecommendationPeriodsPage>? _periodRequest;

  Future<RecommendationPeriodsPage> fetchRecommendationPeriods({int page = 1}) {
    if (page != 1) return _readPeriods(page: page);
    final cached = _firstPeriods;
    if (session.available &&
        cached != null &&
        cached.age.elapsed < const Duration(seconds: 45)) {
      _rememberPeriods(cached.page.items);
      return Future.value(cached.page);
    }
    final pending = _periodRequest;
    if (pending != null) return pending;
    late final Future<RecommendationPeriodsPage> request;
    request = _readPeriods().whenComplete(() {
      if (identical(request, _periodRequest)) _periodRequest = null;
    });
    return _periodRequest = request;
  }

  Future<RecommendationPeriodsPage> _readPeriods({int page = 1}) async {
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
    if (page == 1) _firstPeriods = (page: result, age: Stopwatch()..start());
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
    final seen = <String>{};
    final unique = [
      for (final row in rows)
        if (seen.add(javdbResourceId('${row['id']}'))) row,
    ];
    // A new issue can supersede even a very recent directory page.
    Future<void> resolveDate() async {
      if (_recommendationPeriods.containsKey(actual)) return;
      if (period == -1 && _firstPeriods?.page.items.firstOrNull?.id != actual) {
        _firstPeriods = null;
      }
      try {
        await fetchRecommendationPeriods();
      } on CatalogAccessFailure {
        rethrow;
      } catch (_) {
        // A missing date falls back to the verified issue number.
      }
    }

    final verified = <String, (String, int)>{};
    late List<CatalogItem?> resolved;
    Future<void> resolveMovies() async {
      resolved = await boundedReads(unique, (row) async {
        check();
        final id = javdbResourceId('${row['id']}');
        final number = normalizeJavdbNumber('${row['number']}');
        final known = _detailTypes['javdb:movie:$id'];
        var type = row['type'];
        if (type == null && known != null && known.$1 == number) {
          type = known.$2;
        }
        if (type == null) {
          final detail = await classifyMovie(id);
          check();
          if ('${detail['id']}' != id ||
              normalizeJavdbNumber('${detail['number']}') != number) {
            throw const CatalogFailure('推荐影片资料不匹配，请重试');
          }
          type = detail['type'];
          if (type is int && type >= 0 && type <= 4) {
            verified['javdb:movie:$id'] = (number, type);
          }
        }
        if (type is! int || !const [0, 1, 2, 3, 4].contains(type)) {
          throw const CatalogFailure('推荐影片范围未确认，请重试');
        }
        if (!const [0, 3].contains(type)) return null;
        final item = movie({...row, 'type': type}, fc2Only: false);
        return isRemovedOnlineContent(item) ? null : item;
      });
    }

    await Future.wait([resolveDate(), resolveMovies()]);
    check();
    // Commit only a complete, identified issue. Never retain failed partial reads.
    if (_recommendationPeriods.containsKey(actual)) {
      for (final entry in verified.entries) {
        _rememberType(entry.key, entry.value);
      }
    }
    final items = resolved.whereType<CatalogItem>().toList();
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

  void _rememberType(String id, (String, int) verified) {
    _detailTypes.remove(id);
    _detailTypes[id] = verified;
    while (_detailTypes.length > 128) {
      _detailTypes.remove(_detailTypes.keys.first);
    }
  }

  void _keep(CatalogItem item) {
    if (isRemovedOnlineContent(item)) return;
    _recent.remove(item.id);
    _recent[item.id] = item;
    while (_recent.length > 128) {
      _reviews.remove(_recent.keys.first);
      _detailTypes.remove(_recent.keys.first);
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
    final ticket = _session;
    final saved = await cache?.decode(
      feedCacheKey(owner, q, page, null),
      CacheSnapshots.decodePage,
    );
    _requireCurrent(ticket);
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
    if (isRemovedOnlineScope(id)) throw _removed;
    final ticket = _session;
    _requireCurrent(ticket);
    final saved = await cache?.decode(
      _detailKey(id),
      CacheSnapshots.decodeItem,
    );
    _requireCurrent(ticket);
    if (saved != null && saved.id == id) {
      _checkItem(saved);
      // Older snapshots without a partition must be checked against the site;
      // never reopen an unclassified old animation as a regular film.
      if (saved.kind == ContentKind.movie &&
          saved.movieSource == null &&
          saved.resolvedMovieSource != MovieSource.fc2) {
        return refreshDetail(id);
      }
      // A cache miss goes through the same guard in refreshDetail.
      await _checkDetail(id);
      _requireCurrent(ticket);
      if (saved.kind == ContentKind.actress) invalidateActorStatus();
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
  Future<CatalogItem?> refreshDetail(
    String id, {
    bool includeActorWorks = true,
  }) async {
    if (!isSupplementCatalogId(id)) {
      return base is CatalogSnapshots
          ? (base as CatalogSnapshots).refreshDetail(id)
          : base.load(id);
    }
    final ticket = _session;
    await _checkDetail(id);
    _requireCurrent(ticket);
    final account = owner, generation = cache?.generation;
    final key = _detailKey(id);
    final internal = javdbResourceId(id.split(':')[2]);
    final CatalogItem item;
    if (id.startsWith('javdb:actress:')) {
      invalidateActorStatus();
      final generationAtStart = _actorGeneration;
      final data = await session.read(
        (api) => api.entity(JavdbEntity.actor, internal),
      );
      final raw = javdbObject(data['actor'] ?? data);
      if ('${raw['id']}' != internal) throw const CatalogFailure('演员资料不匹配');
      final zone = id.split(':').length == 4 ? int.parse(id.split(':')[3]) : 3;
      final range = actorRange?.call(zone == 3) ?? MovieRange.all;
      ContentPage? works;
      CatalogFailure? worksError;
      try {
        if (includeActorWorks) {
          works = await fetch(
            FeedQuery(ContentKind.movie, filter: id, movieRange: range),
            0,
          );
        }
      } on CatalogAccessFailure {
        rethrow;
      } on CatalogFailure catch (failure) {
        worksError = failure;
      }
      _requireCurrent(ticket);
      if (generationAtStart == _actorGeneration &&
          const [true, false, 1, 0].contains(data['has_collected'])) {
        _actorStatus = (
          id: internal,
          selected: _actorSelected(data),
          revision: ticket.$2,
        );
      }
      item = actor(
        raw,
        workMetadata: data,
        works: works,
        worksError: worksError,
        zone: zone,
        worksRange: range,
      );
    } else {
      final read = _readMovie(internal);
      final raw = await read.response;
      if ('${raw['id']}' != internal) throw const CatalogFailure('影片资料不匹配');
      item = movie(raw, detail: true, fc2Only: false);
      _checkItem(item);
      _requireCurrent(ticket);
      _detailTypes.remove(id);
      if (raw['type'] case final int type) {
        _rememberType(id, (item.movieCode!, type));
      }
      if (read.reviewCurrent) {
        _reviews[id] = raw['review'] == null
            ? null
            : javdbObject(raw['review']);
      }
    }
    if (account != owner) throw const CatalogAccessFailure('账号状态已变化');
    _checkItem(item);
    _keep(item);
    await cache?.writeJson(
      key,
      CacheSnapshots.item(item),
      generation: generation,
    );
    _requireCurrent(ticket);
    return item;
  }

  Future<Map<String, dynamic>?> review(String id, {bool fresh = false}) async {
    final ticket = _session;
    await _checkDetail(id);
    _requireCurrent(ticket);
    if (!fresh && _reviews.containsKey(id)) return _reviews[id];
    final internal = javdbResourceId(id.split(':').last);
    final read = _readMovie(internal, fresh: fresh);
    final raw = await read.response;
    _requireCurrent(ticket);
    if ('${raw['id']}' != internal) {
      throw const CatalogAccessFailure('账号状态已变化');
    }
    _checkItem(movie(raw, fc2Only: false));
    if (!read.reviewCurrent) throw const CatalogFailure('影片收藏状态已变化，请重试');
    return _reviews[id] = raw['review'] == null
        ? null
        : javdbObject(raw['review']);
  }

  Future<void> setWanted(CatalogItem item, bool selected) async {
    _checkItem(item);
    final account = owner, ticket = _session;
    final before = await review(item.id, fresh: true);
    _requireCurrent(ticket);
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
      _requireCurrent(ticket);
      final after = await review(item.id, fresh: true);
      if ((after?['status'] == 'want_watch') != selected) {
        throw const CatalogFailure('收藏状态尚未确认，请刷新详情核对');
      }
    }
    _requireCurrent(ticket);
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

  void rememberActorStatus(String id, bool selected) {
    _actorStatus = (
      id: javdbActorCollectionId(id).split(':')[2],
      selected: selected,
      revision: session.revision,
    );
  }

  Set<String> reconcileReviews(Set<String> wanted) {
    final changed = {
      for (final e in _reviews.entries)
        if ((e.value?['status'] == 'want_watch') != wanted.contains(e.key))
          e.key,
    };
    for (final id in changed) {
      _reviews.remove(id);
    }
    return changed;
  }

  // The provider family coalesces identical buttons. Bound distinct actors
  // separately so expanding a long cast cannot flood the detail endpoint.
  final _actorReads = <Future<void>>{};
  Future<bool> actorSelected(String id, {bool Function()? isCurrent}) async {
    final internal = javdbActorCollectionId(id).split(':')[2];
    final ticket = _session;
    final fresh = _actorStatus;
    if (fresh != null &&
        fresh.id == internal &&
        fresh.revision == session.revision) {
      _actorStatus = null;
      return fresh.selected;
    }
    while (_actorReads.length >= 3) {
      await Future.any(_actorReads);
      _requireCurrent(ticket);
      // Only queued button reads depend on the provider lifetime. Writes and
      // their confirmation reads must finish even if the user leaves.
      if (isCurrent?.call() == false) {
        throw const CatalogFailure('演员收藏状态读取已取消');
      }
    }
    final slot = Completer<void>();
    _actorReads.add(slot.future);
    try {
      final data = await session.read(
        (api) => api.entity(JavdbEntity.actor, internal),
      );
      _requireCurrent(ticket);
      if ('${javdbObject(data['actor'])['id']}' != internal) {
        throw const CatalogAccessFailure('演员资料或账号状态已变化');
      }
      return _actorSelected(data);
    } finally {
      _actorReads.remove(slot.future);
      slot.complete();
    }
  }

  Future<CatalogItem> setActorFavorite(CatalogItem item, bool selected) async {
    invalidateActorStatus();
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
    invalidateActorStatus();
    final summary = actor(javdbObject(data['actor']), zone: 0);
    _keep(summary);
    await store.setFavorite(id, selected, owner: account, summary: summary);
    check();
    return summary;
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
          name:
              _SupplementCatalogParser._text(row['name']) ??
              item.movieCode ??
              item.title,
          magnet: javdbMagnet(row),
          size: _SupplementCatalogParser._text(row['size']),
          date: _SupplementCatalogParser._text(row['created_at']),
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
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  }) async {
    final all = ids.toList();
    final ticket = _session;
    final normal = await base.summaries(
      all.where((id) => !isSupplementCatalogId(id)),
      decoded: decoded,
    );
    final extra = all.where(isSupplementCatalogId).toList();
    final result = {for (final item in normal) item.id: item};
    if (extra.isNotEmpty && session.available && ticket == _session) {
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
      if (!session.available || ticket != _session) return normal;
      for (final id in missing) {
        try {
          final raw = records['catalog-summary/$id'];
          if (raw == null) continue;
          final previous = decoded?.lookup(id, ticket, raw);
          if (previous != null) {
            result[id] = previous;
            continue;
          }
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
          final movie = CatalogItem(
            id: id,
            kind: ContentKind.movie,
            title: j['title'] as String,
            subtitle: j['subtitle'] as String,
            body: '',
            pageUrl: uri.toString(),
            coverUrl: _SupplementCatalogParser._image(j['cover']),
            movieCode: j['movieCode'] as String?,
            movieSource: MovieSource.values
                .where((value) => value.name == j['movieSource'])
                .firstOrNull,
            releaseDate: j['releaseDate'] as String?,
            resourceTags: List<String>.from(j['resourceTags'] ?? []),
          );
          result[id] = movie;
          decoded?.remember(movie, ticket, raw);
        } on Object {
          /* A damaged summary is not a reason to request every row. */
        }
      }
    }
    return [for (final id in all) ?result[id]];
  }

  @override
  Future<List<CatalogGenre>> fetchGenres() => base.fetchGenres();

  static const movie = _SupplementCatalogParser.movie;
  static const actor = _SupplementCatalogParser.actor;
}
