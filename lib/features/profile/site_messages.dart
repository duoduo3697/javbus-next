import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/local_store.dart';
import '../../shared/state/app_state.dart';

import 'package:html/dom.dart';

import '../../shared/data/catalog.dart';
import '../auth/auth_repository.dart';
import '../auth/javbus_auth_parser.dart';
import '../library/javbus_client.dart';
import '../forum/javbus_forum_parser.dart';
import '../forum/javbus_forum_write_repository.dart';
import 'site_account.dart';

final siteMessagesProvider = Provider<SiteMessagesRepository?>((ref) {
  final account = ref.watch(siteAccountProvider);
  return account == null
      ? null
      : SiteMessagesRepository(account, store: ref.watch(localStoreProvider));
});
final siteUnreadProvider = NotifierProvider<SiteUnread, Map<String, bool>>(
  SiteUnread.new,
);

class SiteUnread extends Notifier<Map<String, bool>> {
  @override
  Map<String, bool> build() => {};
  void update(String owner, bool value) => state = {...state, owner: value};
}

class SitePm {
  const SitePm(
    this.id,
    this.uid,
    this.name,
    this.body,
    this.time, {
    this.avatar,
    this.mine = false,
    this.unread = false,
  });
  final String id, uid, name, body, time;
  final String? avatar;
  final bool mine, unread;
}

class SitePmPage {
  const SitePmPage(this.items, {this.next});
  final List<SitePm> items;
  final Uri? next;
}

class SitePmForm {
  SitePmForm(
    this.owner,
    this.revision,
    this.uid,
    this.page,
    this.action,
    this.hidden,
  );
  final String owner, uid;
  final int revision;
  final Uri page, action;
  final Map<String, String> hidden;
  bool used = false;
}

abstract final class SiteMessageParser {
  static bool uid(String? s) => s != null && RegExp(r'^[1-9]\d*$').hasMatch(s);
  static bool location(Uri u, {String? peer}) {
    final q = u.queryParameters;
    return JavbusClient.isSiteUri(u) &&
        u.path == '/forum/home.php' &&
        q['mod'] == 'space' &&
        q['do'] == 'pm' &&
        (peer == null
            ? q['subop'] == null &&
                  (q['filter'] == null || q['filter'] == 'privatepm')
            : q['subop'] == 'view' &&
                  q['touid'] == peer &&
                  q['type'] == null &&
                  q['plid'] == null) &&
        q.keys.every(
          (k) => {
            'mod',
            'do',
            'filter',
            'subop',
            'touid',
            'page',
            'daterange',
          }.contains(k),
        );
  }

  static String plain(Element element) {
    final copy = element.clone(true);
    for (final e in copy.querySelectorAll('script,style,.pm_o,.o,.xg1')) {
      e.remove();
    }
    for (final e in copy.querySelectorAll('br')) {
      e.replaceWith(Text('\n'));
    }
    for (final e in copy.querySelectorAll('img')) {
      e.replaceWith(Text('[图片]'));
    }
    return copy.text
        .replaceAll('\r', '')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r' *\n *'), '\n')
        .trim();
  }

  static bool? unread(JavbusPage page, {bool noticesOnly = false}) {
    try {
      if (page.status != 200 || JavbusAuthParser.user(page) == null) {
        return null;
      }
    } on CatalogFailure {
      return null;
    }
    // Only the authenticated account navigation is authoritative. Notification
    // bodies, posts and user names cannot manufacture a badge count.
    final links = page.document.querySelectorAll(
      '#um a[href],#myprompt_menu a[href],#toptb .login-detail-wrap a[href]',
    );
    final counts = <int>[];
    bool notices = false, pm = false;
    for (final link in links) {
      final uri = page.uri.resolve(link.attributes['href']!);
      if (!JavbusClient.isSiteUri(uri) ||
          uri.path != '/forum/home.php' ||
          uri.queryParameters['mod'] != 'space') {
        continue;
      }
      final kind = uri.queryParameters['do'];
      if (kind != 'notice' && kind != 'pm') continue;
      if (!RegExp(r'提醒|短消息|私信|消息|通知').hasMatch(link.text)) continue;
      if (kind == 'notice') notices = true;
      if (kind == 'pm') pm = true;
      if (noticesOnly && kind != 'notice') continue;
      final count = RegExp(r'(\d+)\s*[）)]?\s*$').firstMatch(link.text.trim());
      if (count != null) counts.add(int.parse(count[1]!));
    }
    if (counts.any((n) => n > 0)) return true;
    // JavBus removes the counter entry at zero; the signed-in menu remains.
    return notices && (noticesOnly || pm) ? false : null;
  }

  static SitePmPage parse(JavbusPage p, String own, {String? peer}) {
    if (!location(p.uri, peer: peer)) {
      throw const CatalogFailure('私信地址与目标会话不匹配');
    }
    JavbusForumParser.check(p);
    final d = p.document;
    final items = <SitePm>[];
    for (final row in d.querySelectorAll('dl[id^="pmlist_"]')) {
      final link =
          row.querySelector('.avt a[href*="uid="]') ??
          row.querySelector('a[href*="uid="]');
      final raw = link == null
          ? null
          : p.uri.resolve(link.attributes['href']!).queryParameters['uid'];
      // Group conversations are outside the first version.
      if (peer == null && !uid(raw)) continue;
      final author = uid(raw) ? raw! : own;
      final body = row.querySelector(peer == null ? 'dd.pm_c' : 'dd.ptm');
      if (body == null) throw const CatalogFailure('私信内容结构未识别');
      final time = JavbusForumParser.text(body.querySelector('.xg1'));
      final clone = body.clone(true);
      for (final child in clone.querySelectorAll(
        '.o,.pm_o,.xg1,a.xw1,span.xw1,script,style',
      )) {
        child.remove();
      }
      var text = JavbusForumParser.text(clone);
      if (peer != null) {
        // Header and body are separated by the first <br> in Discuz.
        final content = body.clone(true);
        while (content.nodes.isNotEmpty) {
          final first = content.nodes.first;
          first.remove();
          if (first is Element && first.localName == 'br') break;
        }
        for (final c in content.querySelectorAll('.xg1,.pm_o,script,style')) {
          c.remove();
        }
        text = plain(content);
      }
      items.add(
        SitePm(
          row.id.substring(7),
          peer ?? author,
          JavbusForumParser.text(row.querySelector('a.xw1')),
          text,
          time,
          avatar: JavbusForumParser.mediaUri(
            p.uri,
            row.querySelector('.avt img')?.attributes['src'],
          )?.toString(),
          mine: peer != null && author == own,
          unread: row.classes.contains('newpm'),
        ),
      );
    }
    final container = d.querySelector('#pm_ul,.pml,#pmlist');
    if (items.isEmpty &&
        container == null &&
        d.querySelector('.emp') == null &&
        !(peer != null &&
            d.querySelector('form textarea[name="message"]') != null)) {
      throw const CatalogFailure('未能确认私信列表，请重试');
    }
    final href = d.querySelector('.pg a.nxt')?.attributes['href'];
    final next = href == null ? null : p.uri.resolve(href);
    if (next != null &&
        (!location(next, peer: peer) ||
            int.tryParse(next.queryParameters['page'] ?? '') !=
                (int.tryParse(p.uri.queryParameters['page'] ?? '1') ?? 1) +
                    1)) {
      throw const CatalogFailure('私信分页超出当前会话');
    }
    return SitePmPage(items, next: next);
  }

  static SitePmForm form(
    JavbusPage p,
    String owner,
    int revision,
    String peer,
  ) {
    if (!uid(peer)) throw const CatalogFailure('收信人无效');
    final d = JavbusForumWriteParser.document(p);
    final f = d.querySelector('form textarea[name="message"]')?.parent;
    Element? root = f;
    while (root != null && root.localName != 'form') {
      root = root.parent;
    }
    if (root == null) {
      throw CatalogFailure(
        JavbusForumWriteParser.message(d) ?? '当前账号或收信人不允许私信',
      );
    }
    final action = p.uri.resolve(root.attributes['action'] ?? '');
    final q = action.queryParameters;
    if (!JavbusClient.isSiteUri(action) ||
        action.path != '/forum/home.php' ||
        q['mod'] != 'spacecp' ||
        q['ac'] != 'pm' ||
        q['op'] != 'send' ||
        q['touid'] != peer ||
        !q.keys.every(
          (k) => {
            'mod',
            'ac',
            'op',
            'touid',
            'pmid',
            'daterange',
            'handlekey',
            'pmsubmit',
          }.contains(k),
        ) ||
        root.attributes['method']?.toLowerCase() != 'post') {
      throw const CatalogFailure('私信提交入口与收信人不匹配');
    }
    final fields = <String, String>{};
    for (final e in root.querySelectorAll('input[type="hidden"][name]')) {
      final n = e.attributes['name']!;
      if (n != 'referer' && n != 'messageappend') {
        fields[n] = e.attributes['value'] ?? '';
      }
    }
    if (fields.containsKey('plid') ||
        {
          'touid',
          'topmuid',
        }.any((k) => fields.containsKey(k) && fields[k] != peer)) {
      throw const CatalogFailure('私信表单包含其他收信目标');
    }
    if (fields['formhash']?.isNotEmpty != true) {
      throw const CatalogFailure('私信表单已失效');
    }
    if (root.querySelector('[id^="seccode_"]') != null ||
        root.querySelector('input[name="seccodeverify"]') != null) {
      throw const CatalogFailure('网站要求额外验证码，当前私信暂不可发送');
    }
    fields['pmsubmit'] = 'true';
    return SitePmForm(owner, revision, peer, p.uri, action, fields);
  }
}

class SiteMessagesRepository {
  const SiteMessagesRepository(this.account, {this.store});
  final LocalStore? store;
  String get pendingKey => 'pm-pending/${auth.user!.owner}';
  Future<Map<String, dynamic>?> pending() async {
    final raw = await store?.readRecord(pendingKey);
    return raw == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> acknowledgeUnsent() async {
    await store?.writeRecord(pendingKey, null);
  }

  final SiteAccountRepository account;
  AuthRepository get auth => account.auth;
  Uri conversation(String peer) =>
      account.uri('mod=space&do=pm&subop=view&touid=$peer&daterange=0');
  Future<JavbusPage> _root() async {
    final p = await account.read(Uri.parse('$javbusOrigin/forum/'));
    if (p.status != 200 || JavbusAuthParser.user(p)?.uid != auth.user?.uid) {
      throw const CatalogFailure('无法确认当前账号的未读状态');
    }
    return p;
  }

  Future<bool?> unread() async => SiteMessageParser.unread(await _root());
  Future<bool?> markAllNotices() async {
    await auth.requireForumSession();
    final ticket = auth.revision;
    // This GET is a write operation, called exclusively by the menu action.
    final response = await account.read(
      account.uri('mod=space&do=notice&ignore=1'),
    );
    if (response.status != 200) {
      throw const SiteMutationFailure('网站未确认全部已读，请稍后核对', uncertain: true);
    }
    JavbusForumParser.check(response);
    auth.check(ticket);
    final root = await _root();
    if (SiteMessageParser.unread(root, noticesOnly: true) != false) {
      throw const SiteMutationFailure(
        '网站已读状态尚未核对，请刷新后确认，未显示已读成功',
        uncertain: true,
      );
    }
    return SiteMessageParser.unread(root);
  }

  Future<SitePmPage> list({Uri? next}) async {
    final target = next ?? account.uri('mod=space&do=pm&filter=privatepm');
    if (!SiteMessageParser.location(target)) {
      throw const CatalogFailure('私信列表地址无效');
    }
    return SiteMessageParser.parse(await account.read(target), auth.user!.uid);
  }

  Future<SitePmPage> chat(String peer, {Uri? next}) async {
    if (!SiteMessageParser.uid(peer)) throw const CatalogFailure('收信人无效');
    final target = next ?? conversation(peer);
    if (!SiteMessageParser.location(target, peer: peer)) {
      throw const CatalogFailure('会话地址无效');
    }
    return SiteMessageParser.parse(
      await account.read(target),
      auth.user!.uid,
      peer: peer,
    );
  }

  Future<SitePmForm> prepare(String peer) async {
    if (!SiteMessageParser.uid(peer) || peer == auth.user?.uid) {
      throw const CatalogFailure('请选择其他收信人');
    }
    final p = await account.read(account.uri('mod=spacecp&ac=pm&touid=$peer'));
    return SiteMessageParser.form(p, auth.user!.owner, auth.revision, peer);
  }

  Future<SitePmPage> send(SitePmForm f, String text) async {
    auth.check(f.revision);
    if (f.used || f.owner != auth.user?.owner) {
      throw const CatalogFailure('私信表单已失效，请先核对对话');
    }
    if (text.trim().isEmpty || text.length > 2000) {
      throw const CatalogFailure('请填写 1–2000 字的纯文字私信');
    }
    // BBCode, image attachments and group chat are deliberately not sent.
    if (RegExp(
      r'\[/?(?:img|attach|url|flash|audio|video)\b',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw const CatalogFailure('首版私信仅支持纯文字');
    }
    if (await pending() != null) {
      throw const SiteMutationFailure('上次私信结果未确认，请先核对对话', uncertain: true);
    }
    final before = await chat(f.uid);
    await store?.writeRecord(
      pendingKey,
      jsonEncode({'uid': f.uid, 'body': text}),
    );
    auth.check(f.revision);
    f.used = true;
    try {
      final response = await auth.client.post(f.action, {
        ...f.hidden,
        'message': text,
      }, referer: f.page);
      auth.check(f.revision);
      final msg = JavbusForumWriteParser.message(
        JavbusForumWriteParser.document(response),
      );
      if (msg != null && SiteAccountParser.rejected(msg)) {
        await store?.writeRecord(pendingKey, null);
        throw CatalogFailure(msg);
      }
      final after = await chat(f.uid);
      if (!after.items.any(
        (m) =>
            m.mine &&
            m.body.replaceAll(RegExp(r'\s+'), ' ').trim() ==
                text.replaceAll(RegExp(r'\s+'), ' ').trim() &&
            !before.items.any((old) => old.id == m.id),
      )) {
        throw const SiteMutationFailure(
          '发送结果未确认，请先刷新对话核对，勿重复发送',
          uncertain: true,
        );
      }
      await store?.writeRecord(pendingKey, null);
      auth.check(f.revision);
      return after;
    } on SiteMutationFailure {
      rethrow;
    } on CatalogFailure {
      if (await pending() != null) {
        throw const SiteMutationFailure(
          '发送结果未确认，请先核对对话，勿重复发送',
          uncertain: true,
        );
      }
      rethrow;
    } catch (_) {
      throw const SiteMutationFailure(
        '发送结果未确认，请先刷新对话核对，勿重复发送',
        uncertain: true,
      );
    }
  }
}
