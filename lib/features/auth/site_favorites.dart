import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../library/javbus_client.dart';
import '../library/javbus_parser.dart';
import 'auth_repository.dart';
import '../forum/forum_favorites.dart';

final siteFavoritesProvider = Provider<SiteFavorites?>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  return auth == null ? null : SiteFavorites(auth, ref.read(catalogProvider));
});

class SiteFavorites {
  const SiteFavorites(this.auth, this.catalog);
  final AuthRepository auth;
  final CatalogRepository catalog;

  Future<JavbusFavoriteControl> _control(CatalogItem item, int ticket) async {
    auth.check(ticket);
    final sources = <Uri>{};
    Future<JavbusFavoriteControl?> read(String? url) async {
      final source = Uri.tryParse(url ?? '');
      if (source == null ||
          JavbusParser.movieId(source) == null ||
          !sources.add(source)) {
        return null;
      }
      final page = await auth.client.get(source);
      auth.check(ticket);
      return JavbusParser.favoriteControls(page)[item.id];
    }

    if (item.isRemoteMovie) {
      final control = await read(item.pageUrl);
      if (control != null) return control;
    } else if (item.isRemoteActress) {
      for (final url in [
        item.favoritePageUrl,
        catalog.find(item.id)?.favoritePageUrl,
      ]) {
        final control = await read(url);
        if (control != null) return control;
      }
      final full = item.actressInfo == null
          ? await catalog.load(item.id)
          : item;
      auth.check(ticket);
      final works = full?.actressInfo?.firstWorks?.items ?? <CatalogItem>[];
      final first = await read(works.firstOrNull?.pageUrl);
      if (first != null) return first;
      // Actor pages can mix aliases and compilations without the exact control.
      // Search supplies candidates only; stable identity still comes from HTML.
      if (full != null && full.title.trim().isNotEmpty) {
        ContentPage? matches;
        try {
          matches = await catalog.fetch(
            FeedQuery(ContentKind.movie, keyword: full.title),
            0,
          );
        } on CatalogFailure {
          // Existing works remain usable when the optional search is unavailable.
        }
        auth.check(ticket);
        for (final work in matches?.items ?? <CatalogItem>[]) {
          final control = await read(work.pageUrl);
          if (control != null) return control;
        }
      }
      for (final work in works.skip(1)) {
        final control = await read(work.pageUrl);
        if (control != null) return control;
      }
    }
    if (sources.isEmpty) {
      throw const CatalogFailure('网站未提供可验证的收藏入口，暂时无法修改');
    }
    throw const CatalogFailure('未能读取此内容的站内收藏控件，请刷新详情后重试');
  }

  Future<bool> status(CatalogItem item) async {
    if (item.isRemotePost) return ForumFavorites(auth).status(item);
    await auth.requireSession();
    final ticket = auth.revision;
    final value = await _control(item, ticket);
    auth.check(ticket);
    return value.selected;
  }

  Future<void> set(CatalogItem item, bool selected) async {
    auth.client.favoriteRevision++;
    auth.client.favoriteWrites++;
    try {
      await _set(item, selected);
    } finally {
      auth.client.favoriteRevision++;
      auth.client.favoriteWrites--;
    }
  }

  Future<void> _set(CatalogItem item, bool selected) async {
    if (item.isRemotePost) return ForumFavorites(auth).set(item, selected);
    await auth.requireSession(fresh: true);
    final ticket = auth.revision;
    final control = await _control(item, ticket);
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
    final actual = JavbusParser.favoriteControls(actualPage)[item.id];
    if (actual == null || actual.selected != selected) {
      throw CatalogFailure(
        responseValid ? '站内收藏状态未确认，请重试' : '操作结果未确认，已有收藏状态已保留，请稍后重试',
      );
    }
    auth.check(ticket);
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

  Future<List<CatalogItem>> fetch(ContentKind kind) async {
    if (kind == ContentKind.post) return ForumFavorites(auth).fetch();
    if (![ContentKind.movie, ContentKind.actress].contains(kind)) {
      throw const CatalogFailure('收藏类别无效');
    }
    await auth.requireSession(fresh: true);
    final ticket = auth.revision;
    final home = await auth.client.get(Uri.parse('$javbusOrigin/'));
    auth.check(ticket);
    Uri? next;
    for (final a in home.document.querySelectorAll('a[href]')) {
      final uri = home.uri.resolve(a.attributes['href']!);
      if (_matches(uri, kind)) {
        next = uri;
        break;
      }
    }
    if (next == null) throw const CatalogFailure('未找到当前账号的站内收藏入口，请重新登录或稍后重试');
    final visited = <Uri>{};
    final result = <String, CatalogItem>{};
    while (next != null) {
      if (!visited.add(next) || visited.length > 1000) {
        throw const CatalogFailure('收藏分页信息异常，已有缓存已保留');
      }
      final page = await auth.client.get(next);
      auth.check(ticket);
      if (!_matches(page.uri, kind)) {
        throw const CatalogFailure('网站返回了其他收藏类别，已有缓存已保留');
      }
      final items = JavbusParser.favoriteItems(page, kind);
      final waterfall = page.document.querySelector('#waterfall');
      if (items.isEmpty &&
          (waterfall == null ||
              waterfall.children.isNotEmpty ||
              waterfall.text.trim().isNotEmpty) &&
          !RegExp(
            r'(?:沒有|没有|暫無|暂无|尚未|還沒|还没|未有).{0,16}收藏|no favou?rites',
            caseSensitive: false,
          ).hasMatch(page.document.body?.text ?? '')) {
        throw const CatalogFailure('无法确认收藏列表完整性，已有缓存已保留');
      }
      for (final item in items) {
        result[item.id] = item;
      }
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
            return _matches(uri, kind) &&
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
      if (next != null && !_matches(next, kind)) {
        throw const CatalogFailure('收藏分页超出当前类别，已有缓存已保留');
      }
    }
    auth.check(ticket);
    return result.values.toList();
  }
}
