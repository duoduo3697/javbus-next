import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart';

import '../../shared/data/catalog.dart';
import '../auth/javbus_auth_parser.dart';
import '../forum/javbus_forum_parser.dart';
import '../library/javbus_client.dart';
import 'site_account.dart';
import 'site_messages.dart';

class NoticeScope {
  const NoticeScope(this.view, this.type, this.label);
  final String view, type, label;
  String get key => '$view:$type';
  Uri get uri => Uri.parse('$javbusOrigin/forum/home.php').replace(
    queryParameters: {
      'mod': 'space',
      'do': 'notice',
      'view': view,
      if (type.isNotEmpty) 'type': type,
    },
  );
}

class NoticeLink {
  const NoticeLink(this.label, {this.route, this.url});
  final String label;
  final String? route;
  final Uri? url;
}

class SiteNotice {
  const SiteNotice({
    required this.id,
    required this.scope,
    required this.body,
    required this.time,
    required this.name,
    required this.wasUnread,
    this.uid,
    this.avatar,
    this.date,
    this.links = const [],
  });
  final String id, body, time, name;
  final NoticeScope scope;
  final String? uid, avatar;
  final DateTime? date;
  final bool wasUnread;
  final List<NoticeLink> links;
  SiteNotice read() => SiteNotice(
    id: id,
    scope: scope,
    body: body,
    time: time,
    name: name,
    wasUnread: false,
    uid: uid,
    avatar: avatar,
    date: date,
    links: links,
  );
}

class SiteNoticePage {
  const SiteNoticePage(this.scope, this.items, this.scopes, {this.next});
  final NoticeScope scope;
  final List<SiteNotice> items;
  final List<NoticeScope> scopes;
  final Uri? next;
}

abstract final class SiteNoticeParser {
  static const labels = {
    'post': '回复',
    'pcomment': '点评',
    'at': '提到我',
    'activity': '活动提醒',
    'reward': '悬赏提醒',
    'goods': '交易提醒',
  };
  static NoticeScope? scope(Uri u, {String? label}) {
    final q = u.queryParameters;
    if (!JavbusClient.isSiteUri(u) ||
        u.path != '/forum/home.php' ||
        q['mod'] != 'space' ||
        q['do'] != 'notice' ||
        u.queryParametersAll.values.any((v) => v.length != 1) ||
        !{'mypost', 'interactive', 'system'}.contains(q['view']) ||
        !q.keys.every(
          (k) => {'mod', 'do', 'view', 'type', 'page', 'isread'}.contains(k),
        ) ||
        (q['page'] != null && !RegExp(r'^[1-9]\d*$').hasMatch(q['page']!)) ||
        (q['isread'] != null && !{'0', '1'}.contains(q['isread'])) ||
        (q['type']?.isNotEmpty == true &&
            !RegExp(r'^[a-z][a-z0-9_]{0,31}$').hasMatch(q['type']!))) {
      return null;
    }
    final view = q['view']!, type = q['type'] ?? '';
    return NoticeScope(
      view,
      type,
      labels[type] ??
          (view == 'system'
              ? '系统'
              : (label
                            ?.replaceAll(RegExp(r'[（(]\s*\d+\s*[）)]'), '')
                            .trim()
                            .isNotEmpty ==
                        true
                    ? label!.replaceAll(RegExp(r'[（(]\s*\d+\s*[）)]'), '').trim()
                    : view == 'interactive'
                    ? '坛友互动'
                    : '帖子提醒')),
    );
  }

  static NoticeLink? link(Uri base, Element anchor) {
    final u = JavbusForumParser.webUri(base, anchor.attributes['href']);
    if (u == null) return null;
    final label = JavbusForumParser.text(anchor);
    if (label.isEmpty) return null;
    if (!JavbusClient.isSiteUri(u)) {
      // A main-site HTTP URL is not allowed to bypass the site action checks.
      if (u.host == Uri.parse(javbusOrigin).host) return null;
      return NoticeLink(label, url: u);
    }
    final q = u.queryParameters;
    final tid =
        JavbusForumParser.tid(u) ??
        (u.path == '/forum/forum.php' &&
                q['mod'] == 'redirect' &&
                {'findpost', 'lastpost'}.contains(q['goto'])
            ? q['ptid'] ?? q['tid']
            : null);
    if (tid != null && RegExp(r'^[1-9]\d*$').hasMatch(tid)) {
      final pid = q['pid'];
      return NoticeLink(
        label,
        route:
            '/post/javbus:post:$tid${pid != null && RegExp(r'^[1-9]\d*$').hasMatch(pid) ? '?reply=$pid' : ''}',
      );
    }
    final uid = q['uid'];
    if (u.path == '/forum/home.php' &&
        q['mod'] == 'space' &&
        uid != null &&
        RegExp(r'^[1-9]\d*$').hasMatch(uid) &&
        !q.containsKey('action') &&
        !q.containsKey('op')) {
      return NoticeLink(label, route: '/space/javbus:user:$uid');
    }
    if (u.path == '/forum/home.php' &&
        q['mod'] == 'spacecp' &&
        q.keys.every((k) => {'mod', 'ac', 'op', 'suboperation'}.contains(k))) {
      if (q['ac'] == 'credit') return NoticeLink(label, route: '/me/credits');
      if (q['ac'] == 'profile' && (q['op'] == null || q['op'] == 'base')) {
        return NoticeLink(label, route: '/me/account');
      }
    }
    return null;
  }

  static SiteNoticePage parse(JavbusPage p, NoticeScope requested, String uid) {
    final incoming = scope(p.uri);
    if (p.status != 200 || incoming?.key != requested.key) {
      throw const CatalogFailure('提醒分页与当前分类不匹配');
    }
    JavbusForumParser.check(p);
    if (JavbusAuthParser.user(p)?.uid != uid) {
      throw const CatalogFailure('无法确认提醒所属账号，请重新登录');
    }
    final ct = p.document.querySelector('#ct');
    if (ct == null) throw const CatalogFailure('未能识别提醒列表，请重试');
    var effective = requested;
    final scopes = <NoticeScope>[];
    for (final a in ct.querySelectorAll('.tb a[href],.appl a[href]')) {
      final s = scope(p.uri.resolve(a.attributes['href']!), label: a.text);
      if (s == null ||
          s.uri.queryParameters['view'] == 'mypost' && s.type.isEmpty) {
        continue;
      }
      scopes.add(s);
      if (a.parent?.classes.contains('a') == true &&
          a.parent?.parent?.classes.contains('tb') == true &&
          s.view == requested.view) {
        if (requested.type.isNotEmpty && s.type != requested.type) {
          throw const CatalogFailure('网站返回了其他提醒分类');
        }
        effective = s;
      }
    }
    final rows = ct.querySelectorAll('dl[notice],dl[id^="notice_"]');
    if (rows.isEmpty &&
        !ct
            .querySelectorAll('.emp')
            .any((e) => RegExp(r'没有|沒有|暂无|暫無|尚未').hasMatch(e.text))) {
      throw const CatalogFailure('无法确认提醒列表为空，请重试');
    }
    final items = <SiteNotice>[];
    for (final row in rows) {
      final id =
          row.attributes['notice'] ??
          RegExp(r'^notice_(\d+)$').firstMatch(row.id)?[1];
      final body = row.querySelector('.ntc_body');
      if (id == null || !RegExp(r'^[1-9]\d*$').hasMatch(id) || body == null) {
        throw const CatalogFailure('提醒内容结构异常，已保留现有列表');
      }
      final author = JavbusForumParser.userId(row.querySelector('.avt'), p.uri);
      final nameLink = body
          .querySelectorAll('a[href]')
          .where(
            (a) =>
                JavbusForumParser.userId(a, p.uri) == author && author != null,
          )
          .firstOrNull;
      final dateNode = row.querySelector(
        'dt span[title],dt span .xi2[title],dt span',
      );
      final time = JavbusForumParser.text(dateNode);
      final rawDate = dateNode?.attributes['title'] ?? time;
      final normalized = RegExp(
        r'(\d{4})[-/](\d{1,2})[-/](\d{1,2})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?',
      ).firstMatch(rawDate);
      final date = normalized == null
          ? null
          : DateTime.utc(
              int.parse(normalized[1]!),
              int.parse(normalized[2]!),
              int.parse(normalized[3]!),
              int.parse(normalized[4]!),
              int.parse(normalized[5]!),
              int.parse(normalized[6] ?? '0'),
            );
      final copy = body.clone(true);
      for (final e in copy.querySelectorAll('script,style')) {
        e.remove();
      }
      for (final e in copy.querySelectorAll('br')) {
        e.replaceWith(Text('\n'));
      }
      for (final e in copy.querySelectorAll('img')) {
        e.replaceWith(Text(e.attributes['alt'] ?? ''));
      }
      final text = copy.text.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
      if (text.isEmpty) throw const CatalogFailure('网站未提供可读取的提醒内容');
      final links = <NoticeLink>[];
      for (final a in body.querySelectorAll('a[href]')) {
        final value = link(p.uri, a);
        if (value != null &&
            !links.any((e) => e.route == value.route && e.url == value.url)) {
          links.add(value);
        }
      }
      items.add(
        SiteNotice(
          id: id,
          scope: effective,
          body: text,
          time: time,
          date: date,
          uid: author,
          name: JavbusForumParser.text(nameLink).isEmpty
              ? (author == null ? '系统提醒' : '用户 $author')
              : JavbusForumParser.text(nameLink),
          avatar: JavbusForumParser.mediaUri(
            p.uri,
            row.querySelector('.avt img')?.attributes['src'],
          )?.toString(),
          wasUnread: RegExp(
            r'font-weight\s*:\s*(?:bold|[7-9]00)',
            caseSensitive: false,
          ).hasMatch(body.attributes['style'] ?? ''),
          links: links,
        ),
      );
    }
    final current = int.parse(p.uri.queryParameters['page'] ?? '1');
    final nextAnchor = ct.querySelector(
      '.pg a.nxt[href],.pg a[rel="next"][href]',
    );
    Uri? next = nextAnchor == null
        ? null
        : p.uri.resolve(nextAnchor.attributes['href']!);
    final later = ct
        .querySelectorAll('.pg a[href]')
        .map((a) => p.uri.resolve(a.attributes['href']!))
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
      throw const CatalogFailure('提醒分页缺失，请刷新后重试');
    }
    if (next != null &&
        (scope(next)?.key != effective.key ||
            int.tryParse(next.queryParameters['page'] ?? '') != current + 1)) {
      throw const CatalogFailure('提醒下一页与当前分类不匹配');
    }
    return SiteNoticePage(effective, items, scopes, next: next);
  }
}

class SiteNoticeRepository {
  const SiteNoticeRepository(this.account);
  final SiteAccountRepository account;
  Future<SiteNoticePage> page(NoticeScope scope, {Uri? next}) async {
    final uri = next ?? scope.uri;
    if (SiteNoticeParser.scope(uri)?.key != scope.key) {
      throw const CatalogFailure('提醒地址无效');
    }
    final p = await account.read(uri);
    return SiteNoticeParser.parse(p, scope, account.auth.user!.uid);
  }

  Future<bool?> unread() => SiteMessagesRepository(account).unread();
  Future<bool?> markAll() => SiteMessagesRepository(account).markAllNotices();
}

class _NoticeStream {
  _NoticeStream(this.scope);
  NoticeScope scope;
  final buffer = <SiteNotice>[];
  Uri? next;
  Object? error;
  bool loaded = false;
}

final siteNoticeFeedProvider = Provider.autoDispose
    .family<SiteNoticeFeed, String>((ref, owner) {
      final account = ref.watch(siteAccountProvider)!;
      final feed = SiteNoticeFeed(
        SiteNoticeRepository(account),
        owner,
        onUnread: (value) =>
            ref.read(siteUnreadProvider.notifier).update(owner, value),
      );
      ref.onDispose(feed.dispose);
      return feed;
    });

/// One message-page visit owns the buffers and the arrival-time unread snapshot.
class SiteNoticeFeed extends ChangeNotifier {
  SiteNoticeFeed(this.repo, this.owner, {this.onUnread});
  final SiteNoticeRepository repo;
  final String owner;
  final void Function(bool)? onUnread;
  final _streams = <String, _NoticeStream>{};
  final _seen = <String>{};
  final _covered = <String>{};
  List<SiteNotice> items = [];
  bool busy = false, loaded = false, _disposed = false;
  String? error;
  bool _badgeError = false;
  int? _revision;
  int _requestsRemaining = 48;
  bool get hasMore => _streams.values.any(
    (s) => s.buffer.isNotEmpty || s.next != null || !s.loaded,
  );
  void _check() {
    if (_disposed || repo.account.auth.user?.owner != owner) {
      throw const CatalogFailure('账号状态已变化');
    }
    if (_revision != null) repo.account.auth.check(_revision!);
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _add(NoticeScope s) {
    if (_covered.contains(s.key) || _streams.containsKey(s.key)) return;
    if (_streams.length >= 24) throw const CatalogFailure('网站提醒分类数量异常，请稍后重试');
    _streams.putIfAbsent(s.key, () => _NoticeStream(s));
  }

  Future<void> _fetch(_NoticeStream stream, Set<String> failed) async {
    try {
      _check();
      if (_requestsRemaining-- <= 0) {
        throw const CatalogFailure('提醒分页暂未完成，请继续加载');
      }
      final page = await repo.page(
        stream.scope,
        next: stream.loaded ? stream.next : null,
      );
      _check();
      stream.scope = page.scope;
      stream.buffer.addAll(page.items);
      stream.next = page.next;
      stream.loaded = true;
      stream.error = null;
      _covered.add(page.scope.key);
      for (final s in page.scopes) {
        _add(s);
      }
    } catch (e) {
      _check();
      stream.error = e;
      failed.add(stream.scope.key);
    }
  }

  Future<List<SiteNotice>> _take(Set<String> failed) async {
    final batch = <SiteNotice>[];
    while (batch.length < 30) {
      for (final s in _streams.values.toList()) {
        if (s.buffer.isEmpty &&
            (s.next != null || !s.loaded) &&
            !failed.contains(s.scope.key)) {
          await _fetch(s, failed);
        }
      }
      final candidates = _streams.values
          .where((s) => s.buffer.isNotEmpty)
          .toList();
      if (candidates.isEmpty) break;
      final allDated = candidates.every((s) => s.buffer.first.date != null);
      candidates.sort((a, b) {
        final x = a.buffer.first, y = b.buffer.first;
        if (allDated) return y.date!.compareTo(x.date!);
        return BigInt.parse(y.id).compareTo(BigInt.parse(x.id));
      });
      final n = candidates.first.buffer.removeAt(0);
      if (_seen.add(n.id)) batch.add(n);
    }
    return batch;
  }

  Future<void> load({bool refresh = false}) => _load(refresh: refresh);
  Future<void> retry() => _load(badgeOnly: _badgeError);

  Future<void> _load({bool refresh = false, bool badgeOnly = false}) async {
    if (busy || _disposed) return;
    _badgeError = false;
    busy = true;
    _requestsRemaining = 48;
    error = null;
    _emit();
    final previous = items;
    try {
      await repo.account.auth.requireForumSession();
      _check();
      _revision ??= repo.account.auth.revision;
      if (badgeOnly) {
        await _readBadge();
        return;
      }
      final failed = <String>{};
      if (refresh || !loaded) {
        _streams.clear();
        _covered.clear();
        _seen.clear();
        for (final s in const [
          NoticeScope('mypost', 'post', '回复'),
          NoticeScope('mypost', 'pcomment', '点评'),
          NoticeScope('mypost', 'at', '提到我'),
          NoticeScope('interactive', '', '坛友互动'),
          NoticeScope('system', '', '系统'),
        ]) {
          _add(s);
        }
        final visited = <String>{};
        while (true) {
          final entry = _streams.entries
              .where((e) => !visited.contains(e.key))
              .firstOrNull;
          if (entry == null) break;
          visited.add(entry.key);
          if (_covered.contains(entry.key)) {
            _streams.remove(entry.key);
            continue;
          }
          await _fetch(entry.value, failed);
        }
        final first = await _take(failed);
        _check();
        items = first;
        if (failed.isNotEmpty) {
          items = [...first, ...previous.where((n) => _seen.add(n.id))];
        }
      } else {
        final next = await _take(failed);
        _check();
        items = [...items, ...next];
      }
      loaded = true;
      final errors = _streams.values.where((s) => s.error != null).toList();
      if (errors.isNotEmpty) error = '部分提醒读取失败，已保留现有内容，请重试';
      // Publish the confirmed snapshot while keeping pagination and writes
      // serialized until the independent unread check finishes.
      _emit();
      await _readBadge();
    } catch (e) {
      if (!_disposed) error = e is CatalogFailure ? e.message : '提醒读取失败，请重试';
    } finally {
      busy = false;
      _emit();
    }
  }

  Future<void> _readBadge() async {
    _check();
    bool? unread;
    try {
      unread = await repo.unread();
    } catch (_) {
      _check();
      _badgeError = error == null;
      error ??= '网站未读状态核对失败，消息红点保留上次结果';
      return;
    }
    _check();
    if (unread != null) {
      onUnread?.call(unread);
    } else {
      _badgeError = error == null;
      error ??= '网站未读状态暂未确认，消息红点保留上次结果';
    }
  }

  Future<void> markAll() async {
    if (_disposed) throw const CatalogFailure('消息页面已关闭，请重新进入');
    if (busy) throw const CatalogFailure('提醒正在读取，请稍后重试');
    _badgeError = false;
    busy = true;
    error = null;
    _emit();
    try {
      _check();
      final unread = await repo.markAll();
      _check();
      items = items.map((n) => n.read()).toList();
      for (final s in _streams.values) {
        final old = s.buffer.map((n) => n.read()).toList();
        s.buffer
          ..clear()
          ..addAll(old);
      }
      if (unread != null) onUnread?.call(unread);
    } catch (e) {
      if (!_disposed) {
        error = e is CatalogFailure ? e.message : '网站已读状态尚未确认，请重试';
      }
      rethrow;
    } finally {
      busy = false;
      _emit();
    }
  }
}
