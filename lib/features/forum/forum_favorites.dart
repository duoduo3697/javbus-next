import 'package:dio/dio.dart' show CancelToken;
import 'package:html/dom.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/local_store.dart';
import '../auth/auth_repository.dart';
import '../library/javbus_client.dart';
import 'forum_time.dart';
import 'javbus_forum_parser.dart';
import 'javbus_forum_write_repository.dart';

class ForumFavorite {
  const ForumFavorite(this.item, this.favid, this.deleteUri);
  final CatalogItem item;
  final String favid;
  final Uri deleteUri;
}

class ForumFavoritePage {
  const ForumFavoritePage(this.items, this.next);
  final List<ForumFavorite> items;
  final Uri? next;

  ForumFavorite? match(String id) {
    final hits = items.where((r) => r.item.id == id);
    final row = hits.firstOrNull;
    if (row == null) return null;
    if (hits.length != 1 ||
        items.where((r) => r.favid == row.favid).length != 1) {
      throw const CatalogFailure('站内存在重复收藏条目，请先在网站核对');
    }
    return row;
  }
}

abstract final class ForumFavoritesParser {
  static bool matchesList(Uri u, String uid) {
    final p = u.queryParameters;
    return JavbusClient.isSiteUri(u) &&
        u.path == '/forum/home.php' &&
        p['mod'] == 'space' &&
        p['do'] == 'favorite' &&
        (p['uid'] == null ? p['view'] == 'me' : p['uid'] == uid) &&
        (p['type'] == null || {'all', 'thread'}.contains(p['type'])) &&
        (p['page'] == null || RegExp(r'^[1-9]\d*$').hasMatch(p['page']!));
  }

  static bool action(Uri u, {String? tid, String? favid}) {
    final p = u.queryParameters;
    final allowed = favid == null
        ? {
            'mod',
            'ac',
            'type',
            'id',
            'spaceuid',
            'handlekey',
            'infloat',
            'inajax',
            'formhash',
          }
        : {
            'mod',
            'ac',
            'op',
            'favid',
            'type',
            'handlekey',
            'infloat',
            'inajax',
          };
    return JavbusClient.isSiteUri(u) &&
        p.keys.every(allowed.contains) &&
        u.queryParametersAll.values.every((values) => values.length == 1) &&
        u.path == '/forum/home.php' &&
        p['mod'] == 'spacecp' &&
        p['ac'] == 'favorite' &&
        (favid != null
            ? p['op'] == 'delete' &&
                  p['favid'] == favid &&
                  p['id'] == null &&
                  (p['type'] == null || {'all', 'thread'}.contains(p['type']))
            : p['op'] == null &&
                  p['type'] == 'thread' &&
                  p['id'] == tid &&
                  p['favid'] == null);
  }

  static ForumFavoritePage listing(JavbusPage page, String uid) {
    if (!matchesList(page.uri, uid) || page.status != 200) {
      throw const CatalogFailure('收藏页面与当前账号不匹配，已有缓存已保留');
    }
    final d = page.document;
    final container = d.querySelector('#favorite_ul');
    final rows = container?.querySelectorAll('li[id^="fav_"]') ?? <Element>[];
    if (rows.isEmpty &&
        (container == null ||
            container.children.isNotEmpty ||
            container.text.trim().isNotEmpty) &&
        !RegExp(r'还没有相关|還沒有相關|(?:没有|沒有|暂无|暫無).{0,16}(?:收藏|列表)')
            .hasMatch(d.querySelector('.emp')?.text ?? '')) {
      throw const CatalogFailure('无法确认帖子收藏列表，已有缓存已保留');
    }
    final result = <ForumFavorite>[];
    for (final row in rows) {
      final links = row.querySelectorAll('a[href]');
      final threads = links
          .where(
            (a) =>
                JavbusForumParser.postId(
                  page.uri.resolve(a.attributes['href']!),
                ) !=
                null,
          )
          .toList();
      if (threads.isEmpty) {
        // The site's "all" list also includes board favorites. Never import or modify them.
        if (links.any((a) {
          final u = page.uri.resolve(a.attributes['href']!);
          return JavbusClient.isSiteUri(u) &&
              u.path == '/forum/forum.php' &&
              u.queryParameters['mod'] == 'forumdisplay';
        })) {
          continue;
        }
        throw const CatalogFailure('有收藏条目无法识别，已有缓存已保留');
      }
      if (threads.length != 1) throw const CatalogFailure('帖子收藏条目不明确，已有缓存已保留');
      final link = threads.single;
      final uri = page.uri.resolve(link.attributes['href']!);
      final id = JavbusForumParser.postId(uri)!;
      final favid = RegExp(r'^fav_([1-9]\d*)$').firstMatch(row.id)?[1];
      final delete = links
          .where((a) => a.attributes['href']!.contains('op=delete'))
          .firstOrNull;
      final deleteUri = delete == null
          ? null
          : page.uri.resolve(delete.attributes['href']!);
      final checkedId = row
          .querySelector('input[name="favorite[]"]')
          ?.attributes['value'];
      final title = JavbusForumParser.text(link);
      if (favid == null ||
          title.isEmpty ||
          deleteUri == null ||
          !action(deleteUri, favid: favid) ||
          (checkedId != null && checkedId != favid)) {
        throw const CatalogFailure('收藏标识不匹配，已有缓存已保留');
      }
      result.add(
        ForumFavorite(
          CatalogItem(
            id: id,
            kind: ContentKind.post,
            title: title,
            subtitle: '站内帖子收藏',
            body: '',

            pageUrl: JavbusForumParser.threadUri(id).toString(),
            collectedAt: row
                .querySelectorAll('span.xg1')
                .map(
                  (e) =>
                      e.attributes['title'] ??
                      e.querySelector('[title]')?.attributes['title'] ??
                      e.text.trim(),
                )
                .where(
                  (s) => RegExp(
                    r'^\d{4}-\d{1,2}-\d{1,2}(?: \d{1,2}:\d{2}(?::\d{2})?)?$',
                  ).hasMatch(s),
                )
                .firstOrNull,
          ),
          favid,
          deleteUri,
        ),
      );
    }
    final current = int.parse(page.uri.queryParameters['page'] ?? '1');
    final pagination = d.querySelectorAll('.pg a[href]');
    Uri? next;
    final explicit = pagination
        .where(
          (a) => a.classes.contains('nxt') || a.attributes['rel'] == 'next',
        )
        .firstOrNull;
    if (explicit != null) {
      next = page.uri.resolve(explicit.attributes['href']!);
    } else {
      final later = pagination
          .map((a) => page.uri.resolve(a.attributes['href']!))
          .where(
            (u) =>
                (int.tryParse(u.queryParameters['page'] ?? '') ?? 0) > current,
          )
          .toList();
      next = later
          .where(
            (u) => int.tryParse(u.queryParameters['page'] ?? '') == current + 1,
          )
          .firstOrNull;
      if (next == null && later.isNotEmpty) {
        throw const CatalogFailure('收藏分页缺失，已有缓存已保留');
      }
    }
    if (next != null &&
        (!matchesList(next, uid) ||
            (next.queryParameters['type'] ?? 'all') !=
                (page.uri.queryParameters['type'] ?? 'all') ||
            int.tryParse(next.queryParameters['page'] ?? '') != current + 1)) {
      throw const CatalogFailure('收藏下一页超出当前账号或类别，已有缓存已保留');
    }
    return ForumFavoritePage(result, next);
  }

  static ({Uri uri, Map<String, String> fields}) form(
    JavbusPage page, {
    String? tid,
    String? favid,
  }) {
    if (page.status != 200 || !action(page.uri, tid: tid, favid: favid)) {
      throw const CatalogFailure('收藏表单地址不匹配');
    }
    final d = JavbusForumWriteParser.document(page);
    final form = d
        .querySelectorAll('form')
        .where((f) => f.querySelector('input[name="formhash"]') != null)
        .firstOrNull;
    if (form == null) {
      throw CatalogFailure(
        JavbusForumWriteParser.message(d) ?? '网站未提供收藏表单，请重试',
      );
    }
    final uri = page.uri.resolve(form.attributes['action'] ?? '');
    if (form.attributes['method']?.toLowerCase() != 'post' ||
        !action(uri, tid: tid, favid: favid)) {
      throw const CatalogFailure('收藏提交目标不匹配');
    }
    final fields = <String, String>{};
    final allowed = favid == null
        ? {'formhash', 'favoritesubmit', 'handlekey', 'referer', 'description'}
        : {'formhash', 'deletesubmit', 'handlekey', 'referer'};
    for (final input in form.querySelectorAll('input[name]')) {
      final name = input.attributes['name']!;
      if (input.attributes.containsKey('disabled')) continue;
      if (allowed.contains(name)) {
        fields[name] = input.attributes['value'] ?? '';
      }
      if ((name == 'id' || name == 'tid') && input.attributes['value'] != tid ||
          name == 'favid' && input.attributes['value'] != favid) {
        throw const CatalogFailure('收藏表单标识不一致');
      }
    }
    final flag = favid == null ? 'favoritesubmit' : 'deletesubmit';
    if (fields['formhash']?.isNotEmpty != true ||
        fields[flag]?.isNotEmpty != true) {
      throw const CatalogFailure('收藏表单已失效，请重新操作');
    }
    if (favid == null) fields['description'] = '';
    // No user text, callbacks, checkbox groups or opaque navigation is persisted.
    fields.remove('referer');
    return (uri: uri, fields: fields);
  }
}

class ForumFavorites {
  const ForumFavorites(this.auth, {this.store});
  final LocalStore? store;
  final AuthRepository auth;
  static Uri get entry =>
      Uri.parse('$javbusOrigin/forum/home.php?mod=space&do=favorite&view=me');

  Stream<ForumFavorite> _read(
    int ticket, {
    Map<Uri, ForumFavoritePage> checked = const {},
  }) async* {
    Uri? next = entry;
    final visited = <Uri>{};
    final ids = <String>{};
    final favorites = <String>{};
    while (next != null) {
      auth.check(ticket);
      if (!visited.add(next) || visited.length > 1000) {
        throw const CatalogFailure('收藏分页异常，已有缓存已保留');
      }
      final page = checked[next] ?? await _page(next, ticket);
      for (final row in page.items) {
        if (!ids.add(row.item.id) || !favorites.add(row.favid)) {
          throw const CatalogFailure('站内存在重复收藏条目，请先在网站核对');
        }
        yield row;
      }
      next = page.next;
    }
  }

  Future<List<ForumFavorite>> fetch() async {
    await auth.requireForumSession(fresh: true);
    final ticket = auth.revision;
    final result = await _read(ticket).toList();
    auth.check(ticket);
    return result;
  }

  // Dates predict a page only. Never trust cached row numbers or reuse a
  // deletion token. The current account's live row must identify the thread.
  Future<int?> _rank(String id) async {
    final local = store;
    if (local == null) return null;
    final prefix = 'favorite-time/${auth.user!.owner}/';
    final times = await local.records('${prefix}javbus:post:');
    final target = ForumTime.parse(times['$prefix$id']);
    if (target == null) return null;
    return times.values
        .where((s) => ForumTime.parse(s)?.isAfter(target) ?? false)
        .length;
  }

  Future<ForumFavoritePage> _page(Uri uri, int ticket) async {
    auth.check(ticket);
    final response = await auth.client.get(uri);
    auth.check(ticket);
    if ((response.uri.queryParameters['page'] ?? '1') !=
        (uri.queryParameters['page'] ?? '1')) {
      throw const CatalogFailure('收藏分页不匹配，已有缓存已保留');
    }
    return ForumFavoritesParser.listing(response, auth.user!.uid);
  }

  Future<ForumFavorite?> _find(String id, int ticket) async {
    final first = await _page(entry, ticket);
    final checked = {entry: first};
    final hit = first.match(id);
    final next = first.next;
    if (hit != null || next == null) return hit;
    final rank = await _rank(id);
    auth.check(ticket);
    if (rank != null && first.items.isNotEmpty) {
      final estimate = 1 + rank ~/ first.items.length;
      if (estimate > 2 && estimate <= 1000) {
        // A new favorite or a board interleaved in the list may shift a page.
        for (final n in [estimate, estimate + 1, estimate - 1]) {
          if (n > 1000) continue;
          final uri = next.replace(
            queryParameters: {...next.queryParameters, 'page': '$n'},
          );
          final page = await _page(uri, ticket);
          checked[uri] = page;
          final row = page.match(id);
          if (row != null) return row;
        }
      }
    }
    // Only a complete, validated traversal can establish absence.
    await for (final row in _read(ticket, checked: checked)) {
      if (row.item.id == id) return row;
    }
    return null;
  }

  static bool _missingFavorite(JavbusPage page, String favid) {
    if (!ForumFavoritesParser.action(page.uri, favid: favid) ||
        (page.status != 200 && page.status != 404)) {
      return false;
    }
    final doc = JavbusForumWriteParser.document(page);
    final message = JavbusForumWriteParser.message(doc);
    return doc.querySelector('form input[name="deletesubmit"]') == null &&
        message != null &&
        RegExp(r'^(?:抱歉[，,]\s*)?(?:您)?指定的收藏不存在(?:[。！!，,\s]|$)')
            .hasMatch(message);
  }

  Future<({ForumFavorite row, JavbusPage page})?> _deletion(
    CatalogItem item,
    int ticket,
  ) async {
    final owner = auth.user!.owner;
    final saved = await store?.readRecord(PostFavoriteId.key(owner, item.id));
    auth.check(ticket);
    final favid = PostFavoriteId.decode(owner, item.id, saved);
    // Only the numeric ID is stored. Always obtain a fresh, single-row form.
    if (favid != null) {
      final uri = Uri.parse(
        '$javbusOrigin/forum/home.php?mod=spacecp&ac=favorite&op=delete&favid=$favid',
      );
      final page = await auth.client.get(uri, referer: entry);
      auth.check(ticket);
      if (!_missingFavorite(page, favid)) {
        return (row: ForumFavorite(item, favid, uri), page: page);
      }
    }
    // An external remove + re-add gives the same thread a new favid.
    final row = await _find(item.id, ticket);
    if (row == null) return null;
    final page = await auth.client.get(row.deleteUri, referer: entry);
    auth.check(ticket);
    return (row: row, page: page);
  }

  Future<bool> _removed(ForumFavorite row, int ticket) async {
    final page = await auth.client.get(row.deleteUri, referer: entry);
    auth.check(ticket);
    if (_missingFavorite(page, row.favid)) return true;
    ForumFavoritesParser.form(page, favid: row.favid);
    return false;
  }

  // A new favorite normally appears on page one. Use that read as the
  // acknowledgement and ID source, without replacing the rest of the list.
  Future<String?> _addedId(String id, int ticket) async {
    try {
      final first = await _page(entry, ticket);
      return first.match(id)?.favid;
    } on CatalogAccessFailure {
      rethrow;
    } on CatalogFailure catch (e) {
      auth.check(ticket);
      if (e.kind == CatalogFailureKind.rateLimited ||
          e.kind == CatalogFailureKind.verification) {
        rethrow;
      }
    }
    return null;
  }

  static Uri inspectUri(String id) => Uri.parse('$javbusOrigin/forum/home.php')
      .replace(
        queryParameters: {
          'mod': 'spacecp',
          'ac': 'favorite',
          'type': 'thread',
          'id': JavbusForumParser.tid(JavbusForumParser.threadUri(id))!,
        },
      );

  Future<({bool selected, JavbusPage page})> _inspect(
    String id,
    int ticket, {
    CancelToken? cancelToken,
  }) async {
    final uri = inspectUri(id);
    final page = await auth.client.get(
      uri,
      cancelToken: cancelToken,
      referer: JavbusForumParser.threadUri(id),
    );
    auth.check(ticket);
    if (!ForumFavoritesParser.action(
          page.uri,
          tid: uri.queryParameters['id'],
        ) ||
        page.uri.queryParameters.containsKey('formhash')) {
      throw const CatalogFailure('收藏状态查询地址异常');
    }
    final message = JavbusForumWriteParser.message(
      JavbusForumWriteParser.document(page),
    );
    if (message != null &&
        RegExp(r'(?:您已收藏|已经收藏|已經收藏).*(?:重複|重复)').hasMatch(message)) {
      return (selected: true, page: page);
    }
    ForumFavoritesParser.form(page, tid: uri.queryParameters['id']);
    return (selected: false, page: page);
  }

  Future<bool> status(CatalogItem item, {CancelToken? cancelToken}) async {
    await auth.requireForumSession();
    final ticket = auth.revision;
    return (await _inspect(item.id, ticket, cancelToken: cancelToken)).selected;
  }

  Future<String?> set(CatalogItem item, bool selected) async {
    final tid = JavbusForumParser.tid(JavbusForumParser.threadUri(item.id));
    final ticket = auth.revision;
    await auth.requireForumSession(fresh: true);
    auth.check(ticket);
    JavbusPage page;
    ForumFavorite? before;
    if (selected) {
      final inspected = await _inspect(item.id, ticket);
      if (inspected.selected) return null;
      page = inspected.page;
    } else {
      final deletion = await _deletion(item, ticket);
      if (deletion == null) return null;
      before = deletion.row;
      page = deletion.page;
    }
    auth.check(ticket);
    final form = ForumFavoritesParser.form(
      page,
      tid: tid,
      favid: selected ? null : before!.favid,
    );
    Object? failure;
    String? message;
    try {
      final response = await auth.client.post(
        form.uri,
        form.fields,
        referer: page.uri,
      );
      message = JavbusForumWriteParser.message(
        JavbusForumWriteParser.document(response),
      );
    } on Object catch (e) {
      failure = e;
    }
    auth.check(ticket);
    // A lost acknowledgement is resolved by reads; a POST is never replayed.
    bool confirmed;
    try {
      if (selected) {
        final id = await _addedId(item.id, ticket);
        if (id != null) return id;
      }
      confirmed = selected
          ? (await _inspect(item.id, ticket)).selected
          : await _removed(before!, ticket);
    } on CatalogFailure {
      auth.check(ticket);
      throw const CatalogFailure('站内收藏操作未确认，请下拉同步帖子收藏');
    }
    if (!confirmed) {
      throw CatalogFailure(
        failure is CatalogFailure
            ? failure.message
            : message != null && !message.contains('成功')
            ? message
            : '站内收藏操作未确认，已有状态已保留，请稍后重试',
      );
    }
    return null;
  }
}
