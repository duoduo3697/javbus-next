import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/local_store.dart';
import '../../shared/data/cache_snapshots.dart';
import '../../shared/state/app_state.dart';
import '../library/javbus_client.dart';
import '../library/javbus_parser.dart';
import 'auth_repository.dart';
import '../forum/forum_favorites.dart';

final siteFavoritesProvider = Provider<SiteFavorites?>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  return auth == null
      ? null
      : SiteFavorites(
          auth,
          ref.read(catalogProvider),
          cache: ref.read(diskCacheProvider),
          store: ref.read(localStoreProvider),
        );
});

typedef _FavoriteLinks = ({int ticket, List<Uri> entries});
typedef VendorReader = Future<List<CatalogVendor>> Function(String kind);
typedef FavoriteBatch = (
  List<CatalogItem> items,
  Map<String, String> postFavoriteIds,
);

class SiteFavorites {
  SiteFavorites(this.auth, this.catalog, {this.store, this.cache});
  final LocalStore? store;
  final DiskCache? cache;
  final AuthRepository auth;
  final CatalogRepository catalog;

  // A hint for finding fresh controls, never a token or a selected state.
  final _actorPages = <String, String>{};
  (int, int?)? _sourceRevision;

  static String _movieSource(Map<String, dynamic> data) {
    final code = data['movie'] as String;
    final uri = Uri.tryParse('$javbusOrigin/$code');
    if (uri == null ||
        JavbusParser.movieId(uri) == null ||
        uri.pathSegments.single != code) {
      throw const FormatException('Invalid movie source');
    }
    return uri.toString();
  }

  Future<JavbusFavoriteControl> _control(
    CatalogItem item,
    int ticket, {
    CancelToken? cancelToken,
  }) async {
    // Only the private film GET can be aborted. Actor profiles and search
    // results may have other readers, so stop here after each shared await.
    void check() {
      auth.check(ticket);
      if (cancelToken?.cancelError case final error?) throw error;
    }

    check();
    final sources = <String>{};
    final disk = item.isRemoteActress ? cache : null;
    final generation = disk?.generation;
    final clearRevision = disk?.clearRevision;
    late final key = 'v1/actor-source/${auth.user!.owner}/${item.id}';
    var saveSource = false;

    Future<JavbusFavoriteControl?> read(String? url) async {
      if (url == null) return null;
      final source = Uri.tryParse(url);
      if (source == null) return null;
      final movie = JavbusParser.movieId(source);
      if (movie == null || !sources.add(movie)) return null;
      check();
      final page = await auth.client.get(
        source.resolve(source.path),
        cancelToken: cancelToken,
      );
      check();
      final actual = JavbusParser.movieId(page.uri);
      if (page.status != 200 || actual == null) return null;
      sources.add(actual);
      final control = JavbusParser.favoriteControls(page)[item.id];
      if (item.isRemoteActress &&
          control != null &&
          clearRevision == disk?.clearRevision) {
        _actorPages.remove(item.id);
        _actorPages[item.id] = page.uri.resolve(page.uri.path).toString();
        if (_actorPages.length > 64) _actorPages.remove(_actorPages.keys.first);
        if (saveSource && disk != null) {
          await disk.writeJson(key, {
            'movie': page.uri.pathSegments.single,
          }, generation: generation);
          check();
        }
      }
      return control;
    }

    if (item.isRemoteMovie) {
      final control = await read(item.pageUrl);
      if (control != null) return control;
    } else if (item.isRemoteActress) {
      final scope = (ticket, clearRevision);
      if (_sourceRevision != scope) {
        _actorPages.clear();
        _sourceRevision = scope;
      }
      final previous =
          _actorPages[item.id] ?? await disk?.decode(key, _movieSource);
      check();
      if (previous != null && clearRevision == disk?.clearRevision) {
        try {
          final control = await read(previous);
          if (control != null) return control;
        } on CatalogFailure catch (error) {
          if (error is CatalogAccessFailure ||
              error.kind != CatalogFailureKind.unavailable) {
            rethrow;
          }
        }
        check();
        _actorPages.remove(item.id);
        // A missing or mismatched source can be replaced by any exact match.
        saveSource = true;
      }
      for (final url in [
        item.favoritePageUrl,
        catalog.find(item.id)?.favoritePageUrl,
      ]) {
        final control = await read(url);
        if (control != null) return control;
      }
      check();
      final full = item.actressInfo?.firstWorks == null
          ? catalog is CatalogSnapshots
                ? await (catalog as CatalogSnapshots).refreshDetail(item.id)
                : await catalog.load(item.id)
          : item;
      check();
      final works = full?.actressInfo?.firstWorks?.items ?? <CatalogItem>[];
      final first = await read(works.firstOrNull?.pageUrl);
      if (first != null) return first;
      // Only persist hits that otherwise require rediscovering an actor's film.
      saveSource = true;
      // Actor pages can mix aliases and compilations without the exact control.
      // Search supplies candidates only; stable identity still comes from HTML.
      if (full != null && full.title.trim().isNotEmpty) {
        check();
        ContentPage? matches;
        try {
          matches = await catalog.fetch(
            FeedQuery(ContentKind.movie, keyword: full.title),
            0,
          );
        } on CatalogFailure catch (error) {
          if (error is CatalogAccessFailure ||
              error.kind == CatalogFailureKind.rateLimited ||
              error.kind == CatalogFailureKind.verification) {
            rethrow;
          }
          // Existing works remain usable when the optional search is unavailable.
        }
        check();
        for (final work in matches?.items ?? <CatalogItem>[]) {
          final control = await read(work.pageUrl);
          if (control != null) return control;
        }
      }
      for (final work in works.skip(1)) {
        final control = await read(work.pageUrl);
        if (control != null) return control;
      }
      check();
      if (previous != null && disk != null && disk.generation == generation) {
        await disk.remove(key);
      }
    }
    if (sources.isEmpty) {
      throw const CatalogFailure('网站未提供可验证的收藏入口，暂时无法修改');
    }
    throw const CatalogFailure('未能读取此内容的站内收藏控件，请刷新详情后重试');
  }

  Future<bool> status(CatalogItem item, {CancelToken? cancelToken}) async {
    if (cancelToken?.cancelError case final error?) throw error;
    if (item.isRemotePost) {
      return ForumFavorites(auth).status(item, cancelToken: cancelToken);
    }
    await auth.requireSession();
    final ticket = auth.revision;
    final value = await _control(item, ticket, cancelToken: cancelToken);
    auth.check(ticket);
    return value.selected;
  }

  Future<String?> set(CatalogItem item, bool selected) async {
    auth.client.favoriteRevision++;
    auth.client.favoriteWrites++;
    try {
      return await _set(item, selected);
    } finally {
      auth.client.favoriteRevision++;
      auth.client.favoriteWrites--;
    }
  }

  Future<String?> _set(CatalogItem item, bool selected) async {
    if (item.isRemotePost) {
      return ForumFavorites(auth, store: store).set(item, selected);
    }
    await auth.requireSession(fresh: true);
    final ticket = auth.revision;
    final control = await _control(item, ticket);
    await _apply(item.id, control, selected, ticket);
    return null;
  }

  Future<void> _apply(
    String id,
    JavbusFavoriteControl control,
    bool selected,
    int ticket,
  ) async {
    if (control.selected == selected) return;
    final uri = Uri.parse('$javbusOrigin/ajax/addfavorite.php').replace(
      queryParameters: {
        'code': control.code,
        'token': control.token,
        'floor': '${Random().nextInt(1000) + 1}',
      },
    );
    var responseValid = false;
    try {
      final response = await auth.client.post(uri, {}, referer: control.page);
      auth.check(ticket);
      final json = jsonDecode(response.source ?? '') as Map<String, dynamic>;
      if (json['act'] == 'err') throw const CatalogFailure('收藏操作受到网站限制，请稍后再试');
      final title = json['title'] as String?;
      final code = json['code'] as String?;
      final token = json['token'] as String?;
      if (title == null ||
          code?.isNotEmpty != true ||
          token?.isNotEmpty != true ||
          !title.contains('收藏')) {
        throw const CatalogFailure('网站未返回可确认的收藏结果');
      }
      if (title.contains('取消') != selected) {
        throw const CatalogFailure('网站返回的收藏状态与操作不一致');
      }
      responseValid = true;
    } on CatalogFailure catch (error) {
      if (error.message.contains('受到网站限制')) rethrow;
      // Never replay a toggle after timeout: re-read the exact entity instead.
    } on FormatException {
      /* Verify state from a fresh page. */
    } on TypeError {
      /* Unknown response is not success. */
    }
    auth.check(ticket);
    final actualPage = await auth.client.get(control.page);
    auth.check(ticket);
    final actual = JavbusParser.favoriteControls(actualPage)[id];
    if (actual == null || actual.selected != selected) {
      throw CatalogFailure(
        responseValid ? '站内收藏状态未确认，请重试' : '操作结果未确认，已有收藏状态已保留，请稍后重试',
      );
    }
    auth.check(ticket);
  }

  Future<void> setMaker(
    CatalogVendor maker,
    String source,
    bool selected,
  ) async {
    return _setVendor(maker, source, selected, kind: 'studio');
  }

  Future<void> setSeries(CatalogVendor series, String source, bool selected) =>
      _setVendor(series, source, selected, kind: 'series');

  Future<void> setPublisher(
    CatalogVendor publisher,
    String source,
    bool selected,
  ) => _setVendor(publisher, source, selected, kind: 'label');

  Future<void> _setVendor(
    CatalogVendor maker,
    String source,
    bool selected, {
    required String kind,
  }) async {
    final label = {'studio': '制作商', 'series': '系列', 'label': '发行商'}[kind]!;
    if (!maker.id.startsWith('javbus:$kind:') ||
        JavbusParser.taxonomyUri(maker.id) == null ||
        JavbusParser.movieId(Uri.parse(source)) == null) {
      throw CatalogFailure('$label收藏入口无效');
    }
    auth.client.favoriteRevision++;
    auth.client.favoriteWrites++;
    try {
      await auth.requireSession(fresh: true);
      final ticket = auth.revision;
      final page = await auth.client.get(Uri.parse(source));
      auth.check(ticket);
      final control = JavbusParser.favoriteControls(page)[maker.id];
      if (control == null) throw CatalogFailure('未能读取$label收藏控件，请刷新详情');
      await _apply(maker.id, control, selected, ticket);
    } finally {
      auth.client.favoriteRevision++;
      auth.client.favoriteWrites--;
    }
  }

  Future<List<CatalogVendor>> fetchMakers() => _fetchVendors(kind: 'studio');
  Future<List<CatalogVendor>> fetchSeries() => _fetchVendors(kind: 'series');

  Future<List<CatalogVendor>> fetchPublishers() => _fetchVendors(kind: 'label');

  // One refresh may cover all three groups. Resolve the account's entry
  // links once, but validate every category and its pagination independently.
  VendorReader vendorReader() {
    Future<_FavoriteLinks>? links;
    return (kind) => _fetchVendors(kind: kind, links: links ??= _links());
  }

  Future<List<CatalogVendor>> _fetchVendors({
    required String kind,
    Future<_FavoriteLinks>? links,
  }) async {
    final label = {'studio': '制作商', 'series': '系列', 'label': '发行商'}[kind]!;
    final sort = {'studio': '1', 'label': '2', 'series': '3'}[kind]!;
    final pages = _fetchPages((uri) {
      final p = _memberParameters(uri);
      return p['mdl'] == 'favor' && p['sort'] == sort && p['mod'] != 'uc';
    }, links: links);
    final result = <String, CatalogVendor>{};
    await for (final page in pages) {
      final nodes = page.document.querySelectorAll('#waterfall a[href]');
      for (final node in nodes) {
        final id = JavbusParser.vendorId(
          page.uri.resolve(node.attributes['href']!),
        );
        if (id?.startsWith('javbus:$kind:') != true) {
          throw CatalogFailure('$label收藏条目未能完整读取');
        }
        final nameNode = (node.querySelector('.photo-info span') ?? node).clone(
          true,
        );
        for (final badge in nameNode.querySelectorAll('button')) {
          badge.remove();
        }
        final name = nameNode.text.trim();
        if (name.isEmpty) throw CatalogFailure('$label名称未能读取');
        result[id!] = CatalogVendor(id: id, name: name);
      }
      _checkEmpty(page, nodes.length);
    }
    return result.values.toList();
  }

  static void _checkEmpty(JavbusPage page, int count) {
    final waterfall = page.document.querySelector('#waterfall');
    if (count == 0 &&
        (waterfall == null ||
            waterfall.children.isNotEmpty ||
            waterfall.text.trim().isNotEmpty) &&
        !RegExp(
          r'(?:沒有|没有|暫無|暂无|尚未|還沒|还没|未有).{0,16}收藏|no favou?rites',
          caseSensitive: false,
        ).hasMatch(page.document.body?.text ?? '')) {
      throw const CatalogFailure('无法确认收藏列表完整性，已有缓存已保留');
    }
  }

  static Map<String, String> _memberParameters(Uri uri) {
    if (!JavbusClient.isSiteUri(uri) || !uri.path.startsWith('/member/')) {
      return {};
    }
    try {
      return Uri.splitQueryString(
        '${uri.path.substring('/member/'.length).replaceFirst(RegExp(r'^&'), '')}${uri.query.isEmpty ? '' : '&${uri.query}'}',
      );
    } on FormatException {
      return {};
    }
  }

  static bool _matches(Uri uri, ContentKind kind) {
    final p = _memberParameters(uri);
    return p['mdl'] == 'favor' &&
        (kind == ContentKind.movie
            ? p['sort'] == '0' && p['mod'] == 'ce'
            : p['sort'] == '4' && p['mod'] != 'uc');
  }

  // Confine entry URLs to one interactive login pass. A failed lookup must
  // not prevent the next category from trying independently.
  Future<FavoriteBatch> Function(ContentKind) loginReader() {
    _FavoriteLinks? links;
    return (kind) async {
      if (kind == ContentKind.post) return fetch(kind);
      links ??= await _links();
      return _catalogBatch(kind, links: Future.value(links!));
    };
  }

  Future<FavoriteBatch> fetch(ContentKind kind) async {
    if (kind == ContentKind.post) {
      final rows = await ForumFavorites(auth).fetch();
      return (
        [for (final r in rows) r.item],
        {for (final r in rows) r.item.id: r.favid},
      );
    }
    if (![ContentKind.movie, ContentKind.actress].contains(kind)) {
      throw const CatalogFailure('收藏类别无效');
    }
    return _catalogBatch(kind);
  }

  Future<FavoriteBatch> _catalogBatch(
    ContentKind kind, {
    Future<_FavoriteLinks>? links,
  }) async {
    final pages = _fetchPages((uri) => _matches(uri, kind), links: links);
    final result = <String, CatalogItem>{};
    await for (final page in pages) {
      final items = JavbusParser.favoriteItems(page, kind);
      _checkEmpty(page, items.length);
      for (final item in items) {
        result[item.id] = item;
      }
    }
    return (result.values.toList(), const <String, String>{});
  }

  Future<_FavoriteLinks> _links() async {
    await auth.requireSession(fresh: true);
    final ticket = auth.revision;
    final home = await auth.client.get(Uri.parse('$javbusOrigin/'));
    auth.check(ticket);
    return (
      ticket: ticket,
      entries: [
        for (final a in home.document.querySelectorAll('a[href]'))
          if (Uri.tryParse(a.attributes['href']!) case final Uri uri)
            if (home.uri.resolveUri(uri) case final entry
                when _memberParameters(entry)['mdl'] == 'favor')
              entry,
      ],
    );
  }

  Stream<JavbusPage> _fetchPages(
    bool Function(Uri) matches, {
    Future<_FavoriteLinks>? links,
  }) async* {
    final source = await (links ?? _links());
    final ticket = source.ticket;
    auth.check(ticket);
    Uri? next = source.entries.where(matches).firstOrNull;
    if (next == null) throw const CatalogFailure('未找到当前账号的站内收藏入口，请重新登录或稍后重试');
    final visited = <Uri>{};
    while (next != null) {
      if (!visited.add(next) || visited.length > 1000) {
        throw const CatalogFailure('收藏分页信息异常，已有缓存已保留');
      }
      final page = await auth.client.get(next);
      auth.check(ticket);
      if (!matches(page.uri)) {
        throw const CatalogFailure('网站返回了其他收藏类别，已有缓存已保留');
      }
      yield page;
      var link = page.document.querySelector(
        'a#next:not(.disabled), .pagination a[rel="next"], .pagination li.next:not(.disabled) a, a.nxt',
      );
      if (link == null) {
        final pagination = page.document.querySelectorAll(
          '.pagination a[href], .pagination-lg a[href]',
        );
        link = pagination
            .where(
              (a) => RegExp(
                r'下一[頁页]|下[頁页]|next|›',
                caseSensitive: false,
              ).hasMatch('${a.attributes['title'] ?? ''} ${a.text}'),
            )
            .firstOrNull;
        if (link == null) {
          final current =
              int.tryParse(_memberParameters(page.uri)['page'] ?? '1') ?? 1;
          final later = pagination.where((a) {
            final uri = page.uri.resolve(a.attributes['href']!);
            return matches(uri) &&
                (int.tryParse(_memberParameters(uri)['page'] ?? '') ?? 0) >
                    current;
          }).toList();
          link = later
              .where(
                (a) =>
                    (int.tryParse(
                          _memberParameters(
                                page.uri.resolve(a.attributes['href']!),
                              )['page'] ??
                              '',
                        ) ??
                        0) ==
                    current + 1,
              )
              .firstOrNull;
          if (link == null && later.isNotEmpty) {
            throw const CatalogFailure('未能确认收藏的下一页，已有缓存已保留');
          }
        }
      }
      final href = link?.attributes['href'];
      next =
          (href == null ||
              href.isEmpty ||
              href == '#' ||
              link!.parent?.classes.contains('disabled') == true)
          ? null
          : page.uri.resolve(href);
      if (next != null && !matches(next)) {
        throw const CatalogFailure('收藏分页超出当前类别，已有缓存已保留');
      }
    }
    auth.check(ticket);
  }
}
