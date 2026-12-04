import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../shared/data/catalog.dart';
import '../../shared/data/local_store.dart';
import '../auth/auth_repository.dart';
import '../auth/javbus_auth_parser.dart';
import '../library/javbus_client.dart';
import 'forum_write_repository.dart';
import 'javbus_forum_parser.dart';

abstract final class JavbusForumWriteParser {
  static Document document(JavbusPage page) {
    final parts = RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>')
        .allMatches(page.source ?? '')
        .map((m) => m[1]!)
        .toList();
    return parts.isEmpty ? page.document : html.parse(parts.join());
  }

  static String? message(Document document) {
    final node = document
        .querySelector('#messagetext,.alert_error,.alert_info')
        ?.clone(true);
    if (node == null) {
      final script = document
          .querySelectorAll('script')
          .map((s) => s.text)
          .join('\n');
      final error = RegExp(
        r'''errorhandle_[A-Za-z0-9_]+\(\s*['"]([^'"\r\n]+)['"]''',
      ).firstMatch(script)?[1];
      return error == null ? null : html.parseFragment(error).text;
    }
    for (final s in node.querySelectorAll('script,button')) {
      s.remove();
    }
    final value = JavbusForumParser.text(node);
    return value.isEmpty ? null : value;
  }

  static bool matchesAction(Uri u, ForumWriteTarget target) {
    final p = u.queryParameters;
    if (!JavbusClient.isSiteUri(u) ||
        u.path != '/forum/forum.php' ||
        p['tid'] != target.postId.split(':').last) {
      return false;
    }
    if (target.kind == ForumWriteKind.append) {
      return p['mod'] == 'misc' &&
          p['action'] == 'postappend' &&
          p['pid'] == target.pid;
    }
    if (p['mod'] != 'post' || p['action'] != 'reply') return false;
    if (target.kind == ForumWriteKind.comment) {
      return p['comment'] == 'yes' &&
          p['commentsubmit'] == 'yes' &&
          p['pid'] == target.pid;
    }
    return p['comment'] == null &&
        p['replysubmit'] == 'yes' &&
        {'2', '36', '37'}.contains(p['fid']);
  }

  static ForumWriteForm form(
    JavbusPage page,
    ForumWriteTarget target,
    String owner,
  ) {
    final d = document(page);
    final name = target.kind == ForumWriteKind.append
        ? 'postappendmessage'
        : 'message';
    final form = d
        .querySelectorAll('form')
        .where((f) => f.querySelector('textarea[name="$name"]') != null)
        .firstOrNull;
    final input = form?.querySelector('textarea[name="$name"]');
    if (form == null ||
        input == null ||
        input.attributes.containsKey('disabled')) {
      throw ForumWriteFailure(message(d) ?? '站点未提供可提交的表单，请刷新或核对当前权限');
    }
    final action = page.uri.resolve(form.attributes['action'] ?? '');
    if (!matchesAction(action, target) ||
        form.attributes['method']?.toLowerCase() != 'post') {
      throw const ForumWriteFailure('提交地址与当前帖子不匹配');
    }
    final fields = <String, String>{};
    for (final e in form.querySelectorAll('input[name]')) {
      final name = e.attributes['name']!;
      if (e.attributes.containsKey('disabled')) continue;
      if (e.attributes['type'] == 'checkbox' &&
          !e.attributes.containsKey('checked')) {
        continue;
      }
      if ([
        'formhash',
        'posttime',
        'wysiwyg',
        'noticeauthor',
        'noticetrimstr',
        'noticeauthormsg',
        'subject',
        'usesig',
        'handlekey',
        'seccodehash',
        'seccodemodid',
        'secqaahash',
      ].contains(name)) {
        fields[name] = e.attributes['value'] ?? '';
      }
    }
    if (fields['formhash']?.isNotEmpty != true) {
      throw const ForumWriteFailure('提交表单已失效，请重新加载');
    }
    if (fields.containsKey('wysiwyg')) fields['wysiwyg'] = '0';
    final submitName = switch (target.kind) {
      ForumWriteKind.reply => 'replysubmit',
      ForumWriteKind.comment => 'commentsubmit',
      ForumWriteKind.append => 'postappendsubmit',
    };
    final submit = form.querySelector('[name="$submitName"]');
    if (submit?.attributes.containsKey('disabled') == true) {
      throw const ForumWriteFailure('站点暂不允许提交此操作');
    }
    fields[submitName] = submit?.attributes['value'] ?? 'yes';
    Uri? captcha;
    final src = form
        .querySelector('script[id^="seccodejs"]')
        ?.attributes['src'];
    if (src != null) captcha = page.uri.resolve(src);
    final script = form
        .querySelectorAll('script')
        .map((s) => s.text)
        .join('\n');
    final update = RegExp(
      r'''updateseccode\(['"]([A-Za-z0-9]+)['"],[\s\S]*?,\s*['"]([A-Za-z0-9_:]+)['"]\)''',
    ).firstMatch(script);
    if (captcha == null && update != null) {
      captcha = page.uri
          .resolve('misc.php')
          .replace(
            queryParameters: {
              'mod': 'seccode',
              'action': 'update',
              'idhash': update[1]!,
              'modid': update[2]!,
            },
          );
    }
    if (captcha != null) {
      if (!JavbusClient.isSiteUri(captcha) ||
          captcha.path != '/forum/misc.php' ||
          captcha.queryParameters['mod'] != 'seccode') {
        throw const ForumWriteFailure('验证码地址异常');
      }
      fields['seccodehash'] ??= captcha.queryParameters['idhash'] ?? '';
      fields['seccodemodid'] ??= captcha.queryParameters['modid'] ?? '';
    } else if (fields['seccodehash']?.isNotEmpty == true ||
        form.querySelector('[id^="seccode_"]') != null) {
      throw const ForumWriteFailure('未能读取站点验证码，请重新加载表单');
    }
    final question = form.querySelector('[id^="secqaa_"]');
    if (fields['secqaahash']?.isNotEmpty == true && question == null) {
      throw const ForumWriteFailure('站点要求验证问答，当前未能读取题目，请重新加载表单');
    }
    final global = d.querySelectorAll('script').map((s) => s.text).join('\n');
    final min = target.kind == ForumWriteKind.reply
        ? int.tryParse(
            RegExp(r'\bpostminchars\s*=\s*[\x27\x22]?(\d+)')
                    .firstMatch(global)?[1] ??
                '',
          )
        : null;
    final max =
        int.tryParse(input.attributes['maxlength'] ?? '') ??
        (target.kind == ForumWriteKind.reply
            ? int.tryParse(
                RegExp(r'\bpostmaxchars\s*=\s*[\x27\x22]?(\d+)')
                        .firstMatch(global)?[1] ??
                    '',
              )
            : null);
    return ForumWriteForm(
      owner: owner,
      target: target,
      page: page.uri,
      action: action,
      fields: fields,
      captchaScript: captcha,
      question: question == null ? null : JavbusForumParser.text(question),
      questionField: question == null ? null : 'secanswer',
      minLength: min == null || min < 1 ? 1 : min,
      maxLength: max == null || max < 1 ? null : max,
    );
  }
}

class JavbusForumWriteRepository implements ForumWriteRepository {
  JavbusForumWriteRepository(this.auth, this.store);
  final AuthRepository auth;
  final LocalStore store;
  final _sending = <String>{};
  JavbusClient get client => auth.client;
  String get _owner => auth.user?.owner ?? '';
  void _check(String owner) {
    if (_owner != owner || !auth.verified || client.accountOwner != owner) {
      throw const ForumWriteFailure('登录状态已变化，请重新登录后操作');
    }
  }

  void _validate(ForumWriteTarget t) {
    JavbusForumParser.threadUri(t.postId);
    if (JavbusForumParser.postId(t.page) != t.postId ||
        (t.kind != ForumWriteKind.reply &&
            (t.pid == null || !RegExp(r'^[1-9]\d*$').hasMatch(t.pid!)))) {
      throw const ForumWriteFailure('回复目标无效，请重新打开帖子');
    }
  }

  @override
  Future<ForumWriteForm> prepare(ForumWriteTarget target) async {
    _validate(target);
    target = ForumWriteTarget(
      postId: target.postId,
      kind: target.kind,
      page: JavbusForumParser.canonicalThreadUri(target.page),
      pid: target.pid,
      replyTo: target.replyTo,
      label: target.label,
    );
    if (auth.user == null) throw const ForumWriteFailure('登录后才能参与讨论');
    if (!auth.verified) await auth.verify();
    final owner = _owner;
    final revision = auth.revision;
    _check(owner);
    final page = await client.get(target.page);
    _check(owner);
    final thread = JavbusForumParser.thread(page, target.postId);
    final floor = thread.floors.where((f) => f.id == target.pid).firstOrNull;
    if (target.kind != ForumWriteKind.reply && floor == null) {
      throw const ForumWriteFailure('目标楼层已不可用，请刷新帖子');
    }
    if (target.kind == ForumWriteKind.append &&
        floor?.authorId != auth.user!.uid) {
      throw const ForumWriteFailure('只能追评自己的原回复');
    }
    final uri = Uri.parse('$javbusOrigin/forum/forum.php').replace(
      queryParameters: {
        'mod': target.kind == ForumWriteKind.reply ? 'post' : 'misc',
        'action': switch (target.kind) {
          ForumWriteKind.reply => 'reply',
          ForumWriteKind.comment => 'comment',
          ForumWriteKind.append => 'postappend',
        },
        'tid': target.postId.split(':').last,
        if (target.kind == ForumWriteKind.reply)
          'fid': '${thread.item.board!.id}',
        if (target.kind != ForumWriteKind.reply) ...{
          'pid': target.pid!,
          'infloat': 'yes',
          'inajax': '1',
        },
      },
    );
    var form = JavbusForumWriteParser.form(
      await client.get(uri, referer: target.page),
      target,
      owner,
    );
    _check(owner);
    if (form.captchaScript != null) {
      final script = await client.get(form.captchaScript!, referer: form.page);
      final data = await client.image(
        JavbusAuthParser.captchaImage(script),
        referer: form.page,
      );
      _check(owner);
      form = form.withCaptcha(data);
    }
    if (revision != auth.revision) {
      throw const ForumWriteFailure('登录状态已变化，请重新打开编辑器');
    }
    form.sessionRevision = revision;
    return form;
  }

  String _key(String draftKey) => 'forum-pending/$draftKey';
  void _checkDraftKey(String key, String owner) {
    if (owner.isEmpty || !key.startsWith('$owner:')) {
      throw const ForumWriteFailure('草稿不属于当前账号');
    }
  }

  @override
  Future<ForumPendingSubmission?> pending(String draftKey) async {
    _checkDraftKey(draftKey, _owner);
    final value = (await store.records(_key(draftKey)))[_key(draftKey)];
    if (value == null) return null;
    final submission = ForumPendingSubmission.fromJson(
      jsonDecode(value) as Map<String, dynamic>,
    );
    if (submission.owner != _owner || submission.draftKey != draftKey) {
      throw const ForumWriteFailure('提交记录不属于当前账号');
    }
    _validate(submission.target);
    return submission;
  }

  @override
  Future<void> discardPending(ForumPendingSubmission submission) async {
    _check(submission.owner);
    final current = await pending(submission.draftKey);
    if (current == null) return;
    if (jsonEncode(current.toJson()) != jsonEncode(submission.toJson())) {
      throw const ForumWriteFailure('提交记录已变化，请重新核对');
    }
    await store.writeRecord(_key(submission.draftKey), null);
  }

  static String _normal(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();
  static int _occurrences(String source, String text) =>
      RegExp(RegExp.escape(_normal(text))).allMatches(_normal(source)).length;
  Uri _last(JavbusPage page, String id) {
    var last = JavbusForumParser.threadUri(
      id,
      page: int.tryParse(page.uri.queryParameters['page'] ?? '1') ?? 1,
    );
    var n = int.parse(last.queryParameters['page']!);
    for (final a in page.document.querySelectorAll('.pg a[href]')) {
      final u = page.uri.resolve(a.attributes['href']!);
      final p =
          int.tryParse(u.queryParameters['page'] ?? '') ??
          int.tryParse(
            RegExp(r'^/forum/thread-\d+-(\d+)-').firstMatch(u.path)?[1] ?? '',
          );
      if (JavbusForumParser.postId(u) == id && p != null && p > n) {
        n = p;
        last = JavbusForumParser.threadUri(id, page: p);
      }
    }
    return last;
  }

  Uri _commentUri(ForumWriteTarget t) =>
      Uri.parse('$javbusOrigin/forum/forum.php').replace(
        queryParameters: {
          'mod': 'misc',
          'action': 'commentmore',
          'tid': t.postId.split(':').last,
          'pid': t.pid!,
          'inajax': '1',
        },
      );
  Future<ForumPendingSubmission> _baseline(
    ForumWriteForm f,
    String text,
    String key,
  ) async {
    final page = await client.get(f.target.page);
    _check(f.owner);
    final t = JavbusForumParser.thread(page, f.target.postId);
    final lookup = f.target.kind == ForumWriteKind.reply
        ? _last(page, f.target.postId)
        : f.target.page;
    final floors = lookup == page.uri
        ? t.floors
        : JavbusForumParser.thread(
            await client.get(lookup),
            f.target.postId,
          ).floors;
    final uid = f.owner.split(':').last;
    final target = floors.where((p) => p.id == f.target.pid).firstOrNull;
    final beforeMatches = f.target.kind == ForumWriteKind.comment
        ? target!.comments
              .where(
                (c) => c.authorId == uid && _normal(c.body) == _normal(text),
              )
              .length
        : f.target.kind == ForumWriteKind.append
        ? _occurrences(target!.body, text)
        : 0;
    return ForumPendingSubmission(
      owner: f.owner,
      target: f.target,
      message: text,
      lookup: lookup,
      beforeIds: floors.map((f) => f.id).toList(),
      beforeMatches: beforeMatches,
      draftKey: key,
    );
  }

  @override
  Future<ForumSubmitResult> submit(
    ForumWriteForm form,
    String text, {
    required String draftKey,
    String captcha = '',
    String answer = '',
  }) async {
    _check(form.owner);
    _validate(form.target);
    _checkDraftKey(draftKey, form.owner);
    if (form.sessionRevision != auth.revision ||
        !JavbusForumWriteParser.matchesAction(form.action, form.target)) {
      throw const ForumWriteFailure('提交表单或会话已变化，请重新加载');
    }
    if (form.used || !_sending.add(form.owner)) {
      throw const ForumWriteFailure('请勿重复提交，请先核对上次结果');
    }
    var dispatched = false, recorded = false;
    try {
      if (await pending(draftKey) != null) {
        throw const ForumWriteFailure('上次提交结果尚未确认，请先核对帖子', uncertain: true);
      }
      var message = text.trim();
      if (message.isEmpty) throw const ForumWriteFailure('请先输入内容');
      if (form.target.kind == ForumWriteKind.comment &&
          form.target.replyTo != null) {
        message = '回复 ${form.target.replyTo}：$message';
      }
      if (message.runes.length < form.minLength ||
          (form.maxLength != null && message.runes.length > form.maxLength!)) {
        throw ForumWriteFailure(
          '内容长度需满足站点要求：至少 ${form.minLength} 字${form.maxLength == null ? '' : '，最多 ${form.maxLength} 字'}',
        );
      }
      if (form.captchaScript != null && captcha.trim().isEmpty) {
        throw const ForumWriteFailure('请填写验证码');
      }
      if (form.questionField != null && answer.trim().isEmpty) {
        throw const ForumWriteFailure('请填写验证问答');
      }
      final receipt = await _baseline(form, message, draftKey);
      await store.writeRecord(_key(draftKey), jsonEncode(receipt.toJson()));
      recorded = true;
      _check(form.owner);
      form.used = true;
      dispatched = true;
      final response = await client.post(form.action, {
        ...form.fields,
        form.target.kind == ForumWriteKind.append
                ? 'postappendmessage'
                : 'message':
            message,
        if (form.captchaScript != null) 'seccodeverify': captcha.trim(),
        if (form.questionField != null) form.questionField!: answer.trim(),
      }, referer: form.page);
      _check(form.owner);
      final d = JavbusForumWriteParser.document(response);
      final status = JavbusForumWriteParser.message(d);
      final isThread =
          JavbusForumParser.postId(response.uri) == form.target.postId &&
          d.querySelector('.t_f') != null;
      if (!isThread && status != null) {
        final acceptedForReview =
            RegExp(r'^(?:回复|回復|回覆)需要(?:审核|審核)[，,\s]*(?:请|請)等待(?:通过|通過)')
                .hasMatch(status) ||
            (RegExp(r'審核|审核').hasMatch(status) &&
                RegExp(r'成功|已.{0,6}(?:提交|發表|发表)').hasMatch(status));
        if (acceptedForReview &&
            !RegExp(r'不能|無法|无法|失敗|失败|錯誤|错误').hasMatch(status)) {
          return await _finish(
            receipt,
            const ForumSubmitResult(moderated: true),
          );
        }
        if (!RegExp(r'成功|發表了|发表了|已經發佈|已经发布').hasMatch(status)) {
          await store.writeRecord(_key(draftKey), null);
          dispatched = false;
          throw ForumWriteFailure(status);
        }
      }
      final result = await reconcile(receipt);
      if (result != null) return result;
      throw const ForumWriteFailure('提交结果尚未确认，请先核对帖子，避免重复提交', uncertain: true);
    } on ForumWriteFailure {
      if (!dispatched && recorded) {
        await store.writeRecord(_key(draftKey), null);
      }
      rethrow;
    } catch (e) {
      throw ForumWriteFailure(
        dispatched
            ? '提交结果尚未确认，请先核对帖子，避免重复提交'
            : e is CatalogFailure
            ? e.message
            : '未能准备提交，草稿已保留',
        uncertain: dispatched,
      );
    } finally {
      _sending.remove(form.owner);
    }
  }

  Future<ForumSubmitResult> _finish(
    ForumPendingSubmission receipt,
    ForumSubmitResult result,
  ) async {
    _check(receipt.owner);
    var cleared = true;
    try {
      await store.writeDraft(receipt.draftKey, null);
      await store.writeRecord(_key(receipt.draftKey), null);
    } catch (_) {
      cleared = false;
    }
    return ForumSubmitResult(
      pid: result.pid,
      page: result.page,
      moderated: result.moderated,
      draftCleared: cleared,
    );
  }

  @override
  Future<ForumSubmitResult?> reconcile(
    ForumPendingSubmission submission,
  ) async {
    _check(submission.owner);
    _validate(submission.target);
    _checkDraftKey(submission.draftKey, submission.owner);
    final target = submission.target, uid = submission.owner.split(':').last;
    if (target.kind == ForumWriteKind.comment) {
      final p = await client.get(_commentUri(target), referer: target.page);
      _check(submission.owner);
      final comments = JavbusForumParser.comments(
        p,
        target.postId,
        target.pid!,
      ).items;
      final matches = comments
          .where(
            (c) =>
                c.authorId == uid &&
                _normal(c.body) == _normal(submission.message),
          )
          .length;
      if (matches > submission.beforeMatches) {
        return _finish(
          submission,
          ForumSubmitResult(pid: target.pid, page: target.page),
        );
      }
      return null;
    }
    var page = await client.get(submission.lookup);
    _check(submission.owner);
    if (target.kind == ForumWriteKind.reply) {
      final last = _last(page, target.postId);
      if (last != submission.lookup) page = await client.get(last);
    }
    _check(submission.owner);
    final t = JavbusForumParser.thread(page, target.postId);
    final candidates = t.floors
        .where(
          (f) =>
              f.authorId == uid &&
              (target.kind == ForumWriteKind.reply
                  ? !submission.beforeIds.contains(f.id) &&
                        _normal(f.body) == _normal(submission.message)
                  : f.id == target.pid &&
                        _occurrences(f.body, submission.message) >
                            submission.beforeMatches),
        )
        .toList();
    if (candidates.length != 1) return null;
    return _finish(
      submission,
      ForumSubmitResult(pid: candidates.single.id, page: t.uri),
    );
  }
}
