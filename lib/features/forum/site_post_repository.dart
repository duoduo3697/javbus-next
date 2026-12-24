import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/local_store.dart';
import '../../shared/state/app_state.dart';
import '../auth/javbus_auth_parser.dart';
import '../library/javbus_client.dart';
import '../profile/site_account.dart';
import '../profile/javbus_my_content_repository.dart';
import '../profile/my_content_repository.dart';
import 'javbus_forum_parser.dart';
import 'javbus_forum_write_repository.dart';

final sitePostProvider = Provider<SitePostRepository?>((ref) {
  final r = ref.watch(siteAccountProvider);
  return r == null
      ? null
      : SitePostRepository(r, ref.watch(localStoreProvider));
});

class SitePostForm {
  SitePostForm({
    required this.owner,
    required this.revision,
    required this.board,
    required this.page,
    required this.action,
    required this.fields,
    required this.categories,
    this.title = '',
    this.body = '',
    this.category,
    this.draftId,
    this.draftPage,
    this.canSave = false,
    this.canDelete = false,
    this.captchaScript,
    this.upload,
  });
  final String owner;
  final int revision;
  final ForumBoard board;
  final Uri page, action;
  final Map<String, String> fields, categories;
  final String title, body;
  final String? category, draftId;
  final int? draftPage;
  final bool canSave, canDelete;
  final Uri? captchaScript, upload;
  bool used = false;
}

abstract final class SitePostParser {
  static SitePostForm parse(
    JavbusPage p,
    String owner,
    int revision,
    ForumBoard board, {
    String? draftId,
    int? draftPage,
    String? pid,
  }) {
    final d = JavbusForumWriteParser.document(p),
        f = JavbusForumWriteParser.document(p).querySelector('form#postform');
    if (f == null ||
        f.querySelector('textarea[name="message"]') == null ||
        f.querySelector('[name="subject"]') == null) {
      throw CatalogFailure(
        JavbusForumWriteParser.message(d) ?? '网站未开放当前账号的发帖权限',
      );
    }
    final action = p.uri.resolve(f.attributes['action'] ?? '');
    final q = action.queryParameters;
    if (!JavbusClient.isSiteUri(action) ||
        action.path != '/forum/forum.php' ||
        q['mod'] != 'post' ||
        q['action'] != (draftId == null ? 'newthread' : 'edit') ||
        f.attributes['method']?.toLowerCase() != 'post' ||
        (draftId == null && q['fid'] != '${board.id}')) {
      throw const CatalogFailure('发帖表单与当前板块不匹配');
    }
    final fields = <String, String>{};
    for (final e in f.querySelectorAll('input[name]')) {
      final name = e.attributes['name']!, type = e.attributes['type'];
      if (e.attributes.containsKey('disabled') ||
          type == 'file' ||
          type == 'password' ||
          type == 'submit' ||
          name == 'delete' ||
          name == 'save') {
        continue;
      }
      if (type == 'hidden' ||
          (type == 'checkbox' &&
              e.attributes.containsKey('checked') &&
              name == 'usesig')) {
        fields[name] = e.attributes['value'] ?? '';
      }
    }
    if (fields['formhash']?.isNotEmpty != true) {
      throw const CatalogFailure('发帖表单缺少动态校验信息');
    }
    if (draftId != null &&
        ((fields['tid'] ?? q['tid']) != draftId ||
            (fields['pid'] ?? q['pid']) != pid)) {
      throw const CatalogFailure('草稿编辑表单与原草稿不匹配');
    }
    fields['wysiwyg'] = '0';
    fields[draftId == null ? 'topicsubmit' : 'editsubmit'] = 'yes';
    final categories = <String, String>{};
    for (final o in f.querySelectorAll('select[name="typeid"] option')) {
      categories[o.attributes['value'] ?? ''] = JavbusForumParser.text(o);
    }
    final scripts = f.querySelectorAll('script').map((e) => e.text).join('\n');
    final update = RegExp(
      r'''updateseccode\(['"]([A-Za-z0-9]+)['"],[\s\S]*?,\s*['"]([A-Za-z0-9_:]+)['"]\)''',
    ).firstMatch(scripts);
    Uri? captcha;
    if (update != null) {
      captcha = p.uri
          .resolve('misc.php')
          .replace(
            queryParameters: {
              'mod': 'seccode',
              'action': 'update',
              'idhash': update[1]!,
              'modid': update[2]!,
            },
          );
      fields['seccodehash'] = update[1]!;
      fields['seccodemodid'] = update[2]!;
    }
    if (captcha == null &&
        (f.querySelector('[id^="seccode_"]') != null ||
            fields['seccodehash']?.isNotEmpty == true)) {
      throw const CatalogFailure('未识别网站发帖验证码');
    }
    if (f.querySelector('[id^="secqaa_"]') != null ||
        fields['secqaahash']?.isNotEmpty == true) {
      throw const CatalogFailure('网站要求额外验证问答，暂不可发帖');
    }
    final rawUpload = RegExp(r'''['"]([^'"\s]*imgurupload\.php)['"]''')
        .firstMatch(p.source ?? '')?[1];
    final upload = rawUpload == null ? null : p.uri.resolve(rawUpload);
    return SitePostForm(
      owner: owner,
      revision: revision,
      board: board,
      page: p.uri,
      action: action,
      fields: fields,
      categories: categories,
      title: f.querySelector('[name="subject"]')!.attributes['value'] ?? '',
      body: f.querySelector('textarea[name="message"]')!.text,
      category:
          (f.querySelector('select[name="typeid"] option[selected]') ??
                  f.querySelector('select[name="typeid"] option'))
              ?.attributes['value'],
      draftId: draftId,
      draftPage: draftPage,
      canSave:
          f.querySelector('[name="save"]') != null &&
              scripts.contains('save') ||
          f.querySelector('[onclick*="postsave"]') != null,
      canDelete:
          draftId != null && f.querySelector('input[name="delete"]') != null,
      captchaScript: captcha,
      upload: upload,
    );
  }
}

class SitePostRepository {
  const SitePostRepository(this.account, this.store);
  final SiteAccountRepository account;
  final LocalStore store;
  String pendingKey(String owner) => 'site-post-pending/$owner';
  Future<SitePostForm> prepare(ForumBoard board) async {
    final p = await account.read(
      Uri.parse(
        '$javbusOrigin/forum/forum.php?mod=post&action=newthread&fid=${board.id}',
      ),
    );
    return SitePostParser.parse(
      p,
      account.auth.user!.owner,
      account.auth.revision,
      board,
    );
  }

  Future<MyContentEntry?> ownDraft(String tid, {int? pageHint}) async {
    final repo = JavbusMyContentRepository(account.auth);
    final ticket = account.auth.revision;
    Future<MyContentPageData> read(Uri? uri) async {
      final page = await repo.fetch(MyContentKind.draft, next: uri);
      account.auth.check(ticket);
      return page;
    }

    MyContentEntry? match(MyContentPageData page) =>
        page.items.where((e) => e.item.id == 'javbus:post:$tid').firstOrNull;
    MyContentPageData? checked;
    Uri? hinted;
    // A page number can shorten the search but never proves ownership.
    if (pageHint != null && pageHint > 1 && pageHint <= 100) {
      final first = JavbusMyContentParser.entry(MyContentKind.draft);
      final uri = first.replace(
        queryParameters: {...first.queryParameters, 'page': '$pageHint'},
      );
      hinted = uri;
      checked = await read(uri);
      final hit = match(checked);
      if (hit != null) return hit;
    }
    Uri? next;
    final seen = <Uri>{};
    do {
      final page = next == hinted && checked != null
          ? checked
          : await read(next);
      final found = match(page);
      if (found != null) return found;
      next = page.next;
      if (next != null && !seen.add(next)) {
        throw const CatalogFailure('站内草稿分页重复');
      }
    } while (next != null && seen.length < 100);
    if (next != null) throw const CatalogFailure('尚未读完草稿列表，无法确认归属');
    return null;
  }

  Future<SitePostForm> restore(String tid, {int? pageHint}) async {
    final ticket = account.auth.revision;
    final e = await ownDraft(tid, pageHint: pageHint);
    account.auth.check(ticket);
    return _restoreEntry(tid, e, ticket);
  }

  Future<SitePostForm> _restoreEntry(
    String tid,
    MyContentEntry? e,
    int ticket,
  ) async {
    account.auth.check(ticket);
    if (e?.editUri == null || e?.pid == null) {
      throw const CatalogFailure('未在当前账号站内草稿中找到此条记录');
    }
    final q = e!.editUri!.queryParameters;
    final board = JavbusForumParser.board(q['fid']) ?? e.item.board;
    if (board == null) throw const CatalogFailure('草稿不属于已接入板块');
    final p = await account.read(e.editUri!);
    account.auth.check(ticket);
    return SitePostParser.parse(
      p,
      account.auth.user!.owner,
      account.auth.revision,
      board,
      draftId: tid,
      draftPage: e.draftPage,
      pid: e.pid,
    );
  }

  Future<Uint8List?> captcha(SitePostForm f) async {
    if (f.captchaScript == null) return null;
    account.auth.check(f.revision);
    final p = await account.auth.client.get(f.captchaScript!, referer: f.page);
    return account.auth.client.image(
      JavbusAuthParser.captchaImage(p),
      referer: f.page,
    );
  }

  Future<SitePostForm> prepareReplyUpload(Uri page) async {
    final q = page.queryParameters;
    if (!JavbusClient.isSiteUri(page) ||
        page.path != '/forum/forum.php' ||
        q['mod'] != 'post' ||
        q['action'] != 'reply' ||
        q['tid'] == null ||
        !RegExp(r'^[1-9]\d*$').hasMatch(q['tid']!) ||
        !q.keys.every((k) => {'mod', 'action', 'tid', 'pid'}.contains(k))) {
      throw const CatalogFailure('图片编辑入口无效');
    }
    final p = await account.read(page);
    final d = JavbusForumWriteParser.document(p);
    final form = d.querySelector('#postform');
    final uploader = RegExp(r"""['"]([^'"\s]*imgurupload\.php)['"]""")
        .firstMatch(p.source ?? '')?[1];
    final hash = form
        ?.querySelector('input[name="formhash"]')
        ?.attributes['value'];
    if (uploader == null ||
        hash?.isNotEmpty != true ||
        d.querySelector('input[type="file"][name="img"]') == null) {
      throw const CatalogFailure('当前回复未提供图片上传入口');
    }
    return SitePostForm(
      owner: account.auth.user!.owner,
      revision: account.auth.revision,
      board: ForumBoard.discussion,
      page: page,
      action: page,
      fields: {'formhash': hash!},
      categories: {},
      upload: page.resolve(uploader),
    );
  }

  Future<String> upload(SitePostForm f, Uint8List image) async {
    account.auth.check(f.revision);
    final u = f.upload;
    if (f.used ||
        f.owner != account.auth.user?.owner ||
        u == null ||
        !JavbusClient.isSiteUri(u) ||
        u.path != '/forum/imgurupload.php') {
      throw const CatalogFailure('网站未提供可验证的图片上传入口');
    }
    if (image.isEmpty || image.length > 16 * 1024 * 1024) {
      throw const CatalogFailure('图片不能超过 16 MB');
    }
    final png =
        image.length > 8 &&
        image[0] == 137 &&
        image[1] == 80 &&
        image[2] == 78 &&
        image[3] == 71;
    final jpeg =
        image.length > 3 &&
        image[0] == 255 &&
        image[1] == 216 &&
        image[2] == 255;
    final webp =
        image.length > 12 &&
        String.fromCharCodes(image.take(4)) == 'RIFF' &&
        String.fromCharCodes(image.skip(8).take(4)) == 'WEBP';
    if (!png && !jpeg && !webp) {
      throw const CatalogFailure('请选择 JPEG、PNG 或 WebP 图片');
    }
    final p = await account.auth.client.upload(
      u,
      FormData.fromMap({
        'img': MultipartFile.fromBytes(
          image,
          filename: png
              ? 'image.png'
              : webp
              ? 'image.webp'
              : 'image.jpg',
        ),
      }),
      referer: f.page,
    );
    account.auth.check(f.revision);
    String? raw;
    try {
      final j = jsonDecode(p.source ?? '');
      if (j is Map) {
        raw =
            j['link'] as String? ??
            (j['data'] is Map ? j['data']['link'] as String? : null);
      }
    } catch (_) {}
    raw ??= RegExp(
      r'''\[img\](https://[^\s\[]+)\[/img\]''',
      caseSensitive: false,
    ).firstMatch(p.source ?? '')?[1];
    final plain = (p.source ?? '').trim();
    if (raw == null && RegExp(r'^https://[^\s<>]+$').hasMatch(plain)) {
      raw = plain;
    }
    final uri = JavbusForumParser.mediaUri(f.page, raw);
    if (uri == null) throw const CatalogFailure('网站未确认图片上传结果');
    return uri.toString();
  }

  Future<Uri?> submit(
    SitePostForm f,
    String title,
    String body,
    String? category, {
    bool save = false,
    bool delete = false,
    String captcha = '',
  }) async {
    account.auth.check(f.revision);
    final owner = account.auth.user!.owner;
    if (f.used || f.owner != owner) throw const CatalogFailure('发帖表单已失效，请重新读取');
    if (await store.readRecord(pendingKey(owner)) != null) {
      throw const SiteMutationFailure(
        '上次提交结果待核对，请先查看我的主题或站内草稿',
        uncertain: true,
      );
    }
    if (delete && !f.canDelete || save && !f.canSave) {
      throw const CatalogFailure('网站未开放此操作');
    }
    if (!delete &&
        (title.trim().isEmpty || body.trim().isEmpty || title.length > 80)) {
      throw const CatalogFailure('请填写标题和正文，标题最多 80 字');
    }
    if (!delete &&
        f.categories.isNotEmpty &&
        !f.categories.containsKey(category)) {
      throw const CatalogFailure('请选择网站提供的分类');
    }
    if (f.captchaScript != null && captcha.trim().isEmpty) {
      throw const CatalogFailure('请填写验证码');
    }
    if (f.draftId != null &&
        await ownDraft(f.draftId!, pageHint: f.draftPage) == null) {
      throw const CatalogFailure('草稿已不在当前账号草稿箱，已停止提交');
    }
    final beforeIds = <String>{};
    if (f.draftId == null && !delete) {
      final before = await JavbusMyContentRepository(account.auth)
          .fetch(save ? MyContentKind.draft : MyContentKind.topic);
      beforeIds.addAll(before.items.map((e) => e.item.id));
    }
    final fields = {
      ...f.fields,
      'subject': title,
      'message': body,
      'typeid': ?category,
      if (save) 'save': '1',
      if (delete) 'delete': '1',
      if (f.captchaScript != null) 'seccodeverify': captcha,
    };
    // Persist no dynamic form values. A restarted app cannot replay an uncertain POST.
    await store.writeRecord(
      pendingKey(owner),
      jsonEncode({
        'title': title,
        'draftId': f.draftId,
        'save': save,
        'delete': delete,
      }),
    );
    account.auth.check(f.revision);
    f.used = true;
    JavbusPage response;
    try {
      response = await account.auth.client.post(
        f.action,
        fields,
        referer: f.page,
      );
    } catch (_) {
      throw const SiteMutationFailure(
        '提交结果未确认，请先核对我的主题和站内草稿，勿重复发布',
        uncertain: true,
      );
    }
    var definitelyRejected = false;
    try {
      account.auth.check(f.revision);
      final msg = JavbusForumWriteParser.message(
        JavbusForumWriteParser.document(response),
      );
      final id = JavbusForumParser.postId(response.uri);
      if (msg != null && SiteAccountParser.rejected(msg)) {
        await store.writeRecord(pendingKey(owner), null);
        definitelyRejected = true;
        throw CatalogFailure(msg);
      }
      final accepted =
          msg != null && RegExp(r'成功|已保存|等待.{0,12}(?:審核|审核)').hasMatch(msg);
      if (delete) {
        if (!accepted || await ownDraft(f.draftId!) != null) {
          throw const SiteMutationFailure(
            '删除结果尚未核对，请先刷新站内草稿箱',
            uncertain: true,
          );
        }
      } else if (save) {
        account.auth.check(f.revision);
        final entry = f.draftId != null
            ? await ownDraft(f.draftId!, pageHint: f.draftPage)
            : (await JavbusMyContentRepository(account.auth)
                      .fetch(MyContentKind.draft))
                  .items
                  .where(
                    (e) =>
                        e.item.title == title && !beforeIds.contains(e.item.id),
                  )
                  .firstOrNull;
        if (entry == null) {
          throw const SiteMutationFailure('尚未核对到站内草稿，请先刷新草稿箱', uncertain: true);
        }
        final fresh = await _restoreEntry(
          entry.item.id.split(':').last,
          entry,
          f.revision,
        );
        if (fresh.title.trim() != title.trim() ||
            _normal(fresh.body) != _normal(body) ||
            (category != null && fresh.category != category)) {
          throw const SiteMutationFailure(
            '站内草稿内容尚未核对一致，请重新读取确认',
            uncertain: true,
          );
        }
      } else if (id != null) {
        if (beforeIds.contains(id)) {
          throw const SiteMutationFailure(
            '网站返回了已有主题，请先核对我的主题，勿重复发布',
            uncertain: true,
          );
        }
        final readback = JavbusForumParser.thread(
          await account.read(JavbusForumParser.threadUri(id)),
          id,
        );
        final first = readback.floors.where((e) => e.floor == 1).firstOrNull;
        final images = RegExp(
          r'\[img(?:=[^\]]+)?\]([^\[]+)\[/img\]',
          caseSensitive: false,
        );
        final expectedText = body.replaceAll(images, ' ');
        final expectedImages = images
            .allMatches(body)
            .map((m) => JavbusForumParser.mediaUri(f.page, m[1])?.toString())
            .toList();
        if (first == null ||
            first.authorId != account.auth.user!.uid ||
            readback.item.board != f.board ||
            readback.item.title.trim() != title.trim() ||
            _normal(first.body) != _normal(expectedText) ||
            expectedImages.any(
              (url) =>
                  url == null ||
                  !first.content
                      .expand((b) => b.leaves)
                      .any((b) => b.image?.url == url),
            )) {
          throw const SiteMutationFailure(
            '网站返回主题，但作者或内容尚未核对一致，请先查看我的主题',
            uncertain: true,
          );
        }
      } else if (!accepted || !RegExp(r'審核|审核').hasMatch(msg)) {
        throw const SiteMutationFailure(
          '网站未返回可核对的主题结果，请先查看我的主题',
          uncertain: true,
        );
      }
      await store.writeRecord(pendingKey(owner), null);
      return id == null ? null : response.uri;
    } catch (e) {
      if (definitelyRejected || e is SiteMutationFailure) rethrow;
      throw const SiteMutationFailure(
        '提交后的核对尚未完成，请先查看我的主题或站内草稿，勿重复提交',
        uncertain: true,
      );
    }
  }

  static String _normal(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();
  Future<void> acknowledgeUnsent() async {
    await store.writeRecord(pendingKey(account.auth.user!.owner), null);
  }
}
