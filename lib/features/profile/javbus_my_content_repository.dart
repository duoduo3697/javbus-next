import 'package:html/dom.dart';

import '../../shared/data/catalog.dart';
import '../auth/auth_repository.dart';
import '../forum/javbus_forum_parser.dart';
import '../library/javbus_client.dart';
import 'my_content_repository.dart';

abstract final class JavbusMyContentParser {
  static String type(MyContentKind kind) => switch (kind) {
    MyContentKind.topic || MyContentKind.draft => 'thread',
    MyContentKind.reply => 'reply',
    MyContentKind.comment => 'postcomment',
  };
  static Uri entry(MyContentKind kind) =>
      Uri.parse('$javbusOrigin/forum/home.php').replace(
        queryParameters: {
          'mod': 'space',
          'do': 'thread',
          'view': 'me',
          'type': type(kind),
          if (kind == MyContentKind.draft) 'filter': 'save',
        },
      );
  static bool matches(Uri uri, MyContentKind kind, String uid) {
    final p = uri.queryParameters;
    return JavbusClient.isSiteUri(uri) &&
        uri.path == '/forum/home.php' &&
        p['mod'] == 'space' &&
        p['do'] == 'thread' &&
        p['view'] == 'me' &&
        p.keys.every(
          (k) => {
            'mod',
            'do',
            'view',
            'uid',
            'type',
            'filter',
            'page',
            'from',
            'order',
          }.contains(k),
        ) &&
        (p['from'] == null || p['from'] == 'space') &&
        (p['order'] == null ||
            p['order'] == '' ||
            {'dateline', 'lastpost'}.contains(p['order'])) &&
        (p['uid'] == null || p['uid'] == uid) &&
        p['type'] == type(kind) &&
        (kind == MyContentKind.draft
            ? p['filter'] == 'save'
            : (p['filter'] == null || p['filter'] == '')) &&
        (p['page'] == null || RegExp(r'^[1-9]\d*$').hasMatch(p['page']!));
  }

  static Uri spaceEntry(MyContentKind kind, String uid) => entry(kind).replace(
    queryParameters: {
      'mod': 'space',
      'uid': uid,
      'do': 'thread',
      'view': 'me',
      'type': type(kind),
    },
  );
  static bool spaceMatches(Uri uri, MyContentKind kind, String uid) =>
      {MyContentKind.topic, MyContentKind.reply}.contains(kind) &&
      matches(uri, kind, uid) &&
      uri.queryParameters['uid'] == uid;
  static ({String id, String? pid})? target(Uri uri, {bool draft = false}) {
    if (!JavbusClient.isSiteUri(uri) || uri.path != '/forum/forum.php') {
      return null;
    }
    final p = uri.queryParameters;
    final id = JavbusForumParser.postId(uri);
    if (id != null) {
      final pid = p['pid'];
      return (
        id: id,
        pid: pid != null && RegExp(r'^[1-9]\d*$').hasMatch(pid) ? pid : null,
      );
    }
    final redirect = p['mod'] == 'redirect' && p['goto'] == 'findpost';
    final editing =
        draft &&
        p['mod'] == 'post' &&
        p['action'] == 'edit' &&
        p.keys.every(
          (k) => {'mod', 'action', 'fid', 'tid', 'pid', 'extra'}.contains(k),
        ) &&
        {'2', '36', '37'}.contains(p['fid']);
    final tid = redirect
        ? p['ptid']
        : editing
        ? p['tid']
        : null;
    final pid = p['pid'];
    if (tid == null || !RegExp(r'^[1-9]\d*$').hasMatch(tid)) return null;
    final validPid = pid != null && RegExp(r'^[1-9]\d*$').hasMatch(pid);
    if (editing && !validPid) return null;
    return (id: 'javbus:post:$tid', pid: validPid ? pid : null);
  }

  static MyContentPageData parse(
    JavbusPage page,
    MyContentKind kind,
    String uid, {
    bool publicSpace = false,
  }) {
    if (page.status != 200 ||
        !(publicSpace
            ? spaceMatches(page.uri, kind, uid)
            : matches(page.uri, kind, uid))) {
      throw const CatalogFailure('网站返回了其他账号或内容类别');
    }
    final d = page.document;
    JavbusForumParser.check(page);
    final form =
        d.querySelector('#delform') ??
        (publicSpace ? d.querySelector('#ct .tl') : null);
    if (form == null) {
      JavbusForumParser.check(page);
      throw const CatalogFailure('未能识别个人内容列表，请重试');
    }
    final table = form.querySelector('table');
    if (table == null) throw const CatalogFailure('个人内容列表结构异常，请重试');
    final rows = table.querySelectorAll('tr');
    final result = <MyContentEntry>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row.classes.contains('th') || row.querySelector('.emp') != null) {
        continue;
      }
      final th = row.querySelector('th');
      if (th == null) continue;
      Element? anchor;
      for (final a in th.querySelectorAll('a[href]')) {
        if (a.parent?.classes.contains('tps') == true) continue;
        if (target(
              page.uri.resolve(a.attributes['href']!),
              draft: kind == MyContentKind.draft || kind == MyContentKind.topic,
            ) !=
            null) {
          anchor = a;
          break;
        }
      }
      if (anchor == null) throw const CatalogFailure('存在无法识别的个人内容，已有列表已保留');
      final uri = page.uri.resolve(anchor.attributes['href']!);
      var linked = target(
        uri,
        draft: kind == MyContentKind.draft || kind == MyContentKind.topic,
      )!;
      final title = JavbusForumParser.text(anchor);
      if (title.isEmpty) throw const CatalogFailure('个人内容缺少主题标题');
      Element? snippet;
      if (i + 1 < rows.length &&
          rows[i + 1].querySelector('th') == null &&
          rows[i + 1].querySelector('td.xg1') != null) {
        snippet = rows[++i].querySelector('td.xg1');
      }
      final bodyLink = snippet?.querySelector('a[href*="pid="]');
      if (bodyLink != null) {
        final bodyTarget = target(
          page.uri.resolve(bodyLink.attributes['href']!),
        );
        if (bodyTarget == null || bodyTarget.id != linked.id) {
          throw const CatalogFailure('回复或点评的楼层与原帖不匹配');
        }
        linked = bodyTarget;
      }
      final boardLink = row.querySelector('a[href*="mod=forumdisplay"]');
      final board = boardLink == null
          ? null
          : JavbusForumParser.board(
              page.uri
                  .resolve(boardLink.attributes['href']!)
                  .queryParameters['fid'],
            );
      // .by is the thread's last activity, not the current user's reply time.
      final dateNode =
          kind == MyContentKind.topic || kind == MyContentKind.draft
          ? row.querySelector('.by em [title],.by em')
          : snippet?.querySelector('.dateline,[data-dateline]');
      final date =
          dateNode?.attributes['title'] ?? JavbusForumParser.text(dateNode);
      result.add(
        MyContentEntry(
          key: '${kind.name}:${linked.id}:${linked.pid ?? ''}',
          item: CatalogItem(
            id: linked.id,
            kind: ContentKind.post,
            title: title,
            subtitle: board?.label ?? '我的主题',
            body: '',

            board: board,
            pageUrl: JavbusForumParser.threadUri(linked.id).toString(),
          ),
          pid: linked.pid,
          body: JavbusForumParser.text(bodyLink ?? snippet),
          time: date.isEmpty ? null : date,
          draftPage: kind == MyContentKind.draft
              ? int.tryParse(page.uri.queryParameters['page'] ?? '')
              : null,
          editUri:
              uri.queryParameters['mod'] == 'post' &&
                  uri.queryParameters['action'] == 'edit'
              ? uri
              : null,
        ),
      );
    }
    if (result.isEmpty &&
        !table
            .querySelectorAll('.emp')
            .any((e) => RegExp(r'没有|沒有|暂无|暫無|尚未').hasMatch(e.text))) {
      throw const CatalogFailure('无法确认个人内容为空，请重试');
    }
    final current = int.parse(page.uri.queryParameters['page'] ?? '1');
    final links = d.querySelectorAll('.pg a[href]');
    final nextLink = links
        .where(
          (a) => a.classes.contains('nxt') || a.attributes['rel'] == 'next',
        )
        .firstOrNull;
    Uri? next = nextLink == null
        ? null
        : page.uri.resolve(nextLink.attributes['href']!);
    final later = links
        .map((a) => page.uri.resolve(a.attributes['href']!))
        .where(
          (u) => (int.tryParse(u.queryParameters['page'] ?? '') ?? 0) > current,
        )
        .toList();
    next ??= later
        .where(
          (u) => int.tryParse(u.queryParameters['page'] ?? '') == current + 1,
        )
        .firstOrNull;
    if (next == null && later.isNotEmpty) {
      throw const CatalogFailure('个人内容分页缺失，请刷新后重试');
    }
    if (next != null &&
        (!(publicSpace
                ? spaceMatches(next, kind, uid)
                : matches(next, kind, uid)) ||
            int.tryParse(next.queryParameters['page'] ?? '') != current + 1)) {
      throw const CatalogFailure('个人内容下一页与当前账号或类别不匹配');
    }
    return MyContentPageData(result, next: next);
  }
}

class JavbusMyContentRepository implements MyContentRepository {
  const JavbusMyContentRepository(this.auth);
  final AuthRepository auth;
  @override
  Future<MyContentPageData> fetch(MyContentKind kind, {Uri? next}) async {
    await auth.requireForumSession();
    final ticket = auth.revision;
    final uid = auth.user!.uid;
    final uri = next ?? JavbusMyContentParser.entry(kind);
    if (!JavbusMyContentParser.matches(uri, kind, uid)) {
      throw const CatalogFailure('个人内容分页目标无效');
    }
    final response = await auth.client.get(uri);
    auth.check(ticket);
    return JavbusMyContentParser.parse(response, kind, uid);
  }
}

class SiteSpaceContentRepository implements MyContentRepository {
  const SiteSpaceContentRepository(this.auth, this.uid);
  final AuthRepository auth;
  final String uid;
  @override
  Future<MyContentPageData> fetch(MyContentKind kind, {Uri? next}) async {
    await auth.requireForumSession();
    final ticket = auth.revision;
    final uri = next ?? JavbusMyContentParser.spaceEntry(kind, uid);
    if (!JavbusMyContentParser.spaceMatches(uri, kind, uid)) {
      throw const CatalogFailure('空间分页地址无效');
    }
    final response = await auth.client.get(uri);
    auth.check(ticket);
    return JavbusMyContentParser.parse(response, kind, uid, publicSpace: true);
  }
}
