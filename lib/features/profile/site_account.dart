import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../shared/data/catalog.dart';
import '../auth/auth_repository.dart';
import '../auth/javbus_auth_parser.dart';
import '../library/javbus_client.dart';
import '../forum/javbus_forum_parser.dart';
import '../forum/javbus_forum_write_repository.dart';

final siteAccountProvider = Provider<SiteAccountRepository?>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  return auth == null ? null : SiteAccountRepository(auth);
});

class SiteProfile {
  const SiteProfile(this.uid, this.name, this.fields, {this.avatar});
  final String uid, name;
  final Map<String, String> fields;
  final String? avatar;
}

class SiteField {
  const SiteField({
    required this.name,
    required this.label,
    required this.type,
    required this.value,
    this.options = const {},
    this.required = false,
    this.maxLength,
    this.district,
    this.districtIds = const {},
  });
  final String name, label, type, value;
  final Map<String, String> options;
  final bool required;
  final int? maxLength;
  final ({String container, List<String> names, int level, int change})?
  district;
  final Map<String, String> districtIds;
  bool get secret => type == 'password' || name.contains('answer');
}

class SiteForm {
  SiteForm({
    required this.owner,
    required this.revision,
    required this.page,
    required this.action,
    required this.kind,
    required this.hidden,
    required this.fields,
    this.captchaScript,
  });
  final String owner, kind;
  final int revision;
  final Uri page, action;
  final Map<String, String> hidden;
  final List<SiteField> fields;
  final Uri? captchaScript;
  bool used = false;
}

class SiteTable {
  const SiteTable(
    this.headers,
    this.rows, {
    this.next,
    this.serverTime,
    this.timeOffset,
  });
  final List<String> headers;
  final List<List<String>> rows;
  final Uri? next;
  final DateTime? serverTime;
  final Duration? timeOffset;
}

class SiteMutationFailure extends CatalogFailure {
  const SiteMutationFailure(super.message, {this.uncertain = false});
  final bool uncertain;
}

abstract final class SiteAccountParser {
  static Duration? timeOffset(JavbusPage page) {
    final footer = page.document
        .querySelectorAll('#ft,#footer,body > footer')
        .map((e) => e.text)
        .join(' ');
    final zone = RegExp(
      r'GMT\s*([+-])\s*(\d{1,2})(?::(\d{2}))?',
      caseSensitive: false,
    ).firstMatch(footer);
    if (zone == null) return null;
    final hours = int.parse(zone[2]!), minutes = int.parse(zone[3] ?? '0');
    if (minutes >= 60 || hours > 14 || (hours == 14 && minutes != 0)) {
      return null;
    }
    return Duration(
      minutes: (hours * 60 + minutes) * (zone[1] == '-' ? -1 : 1),
    );
  }

  static Element? ancestor(Element e, String tag) {
    Element? p = e;
    while (p != null) {
      if (p.localName == tag) return p;
      p = p.parent;
    }
    return null;
  }

  static bool rejected(String message) =>
      RegExp(r'抱歉|失敗|失败|錯誤|错误|無權|无权|無法|无法|禁止|不允許|不允许|不成功|未成功|不存在|沒有權限|没有权限')
          .hasMatch(message);
  static String radioLabel(Element e, String fallback) {
    final nodes = e.parent?.nodes;
    if (nodes == null) return fallback;
    final index = nodes.indexOf(e);
    return index >= 0 && index + 1 < nodes.length
        ? nodes[index + 1].text?.trim() ?? fallback
        : fallback;
  }

  static String text(Element? e) => JavbusForumParser.text(e);
  static Document document(JavbusPage p) => JavbusForumWriteParser.document(p);
  static bool formAction(Uri uri, String kind) {
    if (!JavbusClient.isSiteUri(uri) ||
        uri.path != '/forum/home.php' ||
        uri.queryParameters['mod'] != 'spacecp') {
      return false;
    }
    final p = uri.queryParameters;
    if (!p.keys.every((k) => {'mod', 'ac', 'op', 'ref'}.contains(k))) {
      return false;
    }
    return switch (kind) {
      'profile' =>
        p['ac'] == 'profile' &&
            {null, 'base', 'contact', 'edu', 'work', 'info'}.contains(p['op']),
      'security' =>
        p['ac'] == 'profile' && {null, 'password'}.contains(p['op']),
      'privacy' =>
        p['ac'] == 'privacy' &&
            {null, 'base', 'profile', 'filter'}.contains(p['op']),
      'avatar' => p['ac'] == 'avatar',
      _ => false,
    };
  }

  static SiteForm form(
    JavbusPage page,
    String kind,
    String owner,
    int revision,
  ) {
    final d = document(page);
    final form = d
        .querySelectorAll('form')
        .where(
          (f) =>
              f.attributes['method']?.toLowerCase() == 'post' &&
              formAction(page.uri.resolve(f.attributes['action'] ?? ''), kind),
        )
        .firstOrNull;
    if (form == null) {
      throw CatalogFailure(
        JavbusForumWriteParser.message(d) ?? '网站未提供当前账号可提交的表单',
      );
    }
    final hidden = <String, String>{}, fields = <SiteField>[];
    for (final e in form.querySelectorAll(
      'input[name],textarea[name],select[name],button[name]',
    )) {
      final name = e.attributes['name']!;
      var type = e.localName == 'select'
          ? 'select'
          : e.localName == 'textarea'
          ? 'textarea'
          : e.attributes['type'] ?? 'text';
      if (e.attributes.containsKey('disabled') || name == 'referer') continue;
      if (type == 'file' ||
          type == 'button' ||
          name.endsWith('submitbtn') ||
          name.endsWith('_btn')) {
        continue;
      }
      if (type == 'hidden' || type == 'submit' || e.localName == 'button') {
        hidden[name] = e.attributes['value'] ?? 'true';
        continue;
      }
      if (fields.any((f) => f.name == name)) continue;
      String? radioValue;
      final options = <String, String>{};
      if (type == 'radio') {
        for (final radio
            in form
                .querySelectorAll('input[type="radio"]')
                .where((r) => r.attributes['name'] == name)) {
          final value = radio.attributes['value'] ?? '';
          final label = radio.parent?.localName == 'label'
              ? text(radio.parent)
              : radioLabel(radio, value);
          options[value] = label.isEmpty ? value : label;
          if (radio.attributes.containsKey('checked')) radioValue = value;
        }
        radioValue ??= options.keys.firstOrNull ?? '';
        type = 'select';
      }

      if (type == 'select') {
        for (final o in e.querySelectorAll('option')) {
          options[o.attributes['value'] ?? o.text] = text(o);
        }
      }
      final raw = type == 'textarea'
          ? e.text
          : type == 'select'
          ? radioValue ??
                (e.querySelector('option[selected]') ??
                        e.querySelector('option'))
                    ?.attributes['value'] ??
                ''
          : type == 'checkbox'
          ? (e.attributes.containsKey('checked')
                ? e.attributes['value'] ?? '1'
                : '')
          : e.attributes['value'] ?? '';
      var label = text(ancestor(e, 'tr')?.querySelector('th'));
      if (label.isEmpty && e.id.isNotEmpty) {
        label = text(
          form
              .querySelectorAll('label')
              .where((l) => l.attributes['for'] == e.id)
              .firstOrNull,
        );
      }
      const labels = {
        'birthyear': '出生年份',
        'birthmonth': '出生月份',
        'birthday': '出生日期',
        'birthprovince': '出生省份',
        'birthcity': '出生城市',
        'birthdist': '出生地区',
        'resideprovince': '居住省份',
        'residecity': '居住城市',
        'residedist': '居住地区',
        'oldpassword': '旧密码',
        'newpassword': '新密码',
        'newpassword2': '确认新密码',
        'answernew': '安全提问答案',
        'emailnew': '邮箱',
        'questionidnew': '安全提问',
      };
      if (labels.containsKey(name)) {
        label = '${label.startsWith('*') ? '*' : ''}${labels[name]}';
      }
      if (label.isEmpty) {
        label =
            labels[name] ??
            e.attributes['placeholder'] ??
            e.attributes['title'] ??
            name;
      }
      if (name.startsWith('privacy[')) label = '$label · 可见范围';
      final change = RegExp(
        r"""showdistrict\(['"]([A-Za-z0-9_]+)['"],\s*\[([^\]]+)\],\s*([1-4]),\s*([1-4])""",
      ).firstMatch(e.attributes['onchange'] ?? '');
      final names = change == null
          ? <String>[]
          : RegExp(r"""['"]([a-z]+)['"]""")
                .allMatches(change[2]!)
                .map((m) => m[1]!)
                .toList();
      fields.add(
        SiteField(
          name: name,
          district:
              change == null ||
                  names.isEmpty ||
                  !names.every(
                    (n) => RegExp(
                      r'^(birth|reside)(province|city|dist|community)$',
                    ).hasMatch(n),
                  )
              ? null
              : (
                  container: change[1]!,
                  names: names,
                  level: int.parse(change[3]!),
                  change: int.parse(change[4]!),
                ),
          districtIds: {
            for (final o in e.querySelectorAll('option[did]'))
              (o.attributes['value'] ?? o.text): o.attributes['did']!,
          },
          label: label,
          type: type,
          value: type == 'password' ? '' : raw,
          options: options,
          required:
              e.attributes.containsKey('required') || label.startsWith('*'),
          maxLength: int.tryParse(e.attributes['maxlength'] ?? ''),
        ),
      );
    }
    if (kind == 'profile' && fields.any((f) => f.name == 'oldpassword') ||
        kind == 'security' && !fields.any((f) => f.name == 'oldpassword')) {
      throw const CatalogFailure('网站返回了其他账号表单');
    }
    if (kind == 'profile' && hidden.containsKey('passwordsubmit') ||
        kind == 'security' && hidden.containsKey('profilesubmit')) {
      throw const CatalogFailure('账号表单提交类型不匹配');
    }
    if (hidden['formhash']?.isNotEmpty != true) {
      throw const CatalogFailure('表单缺少动态校验信息，请重新加载');
    }
    final script = form
        .querySelectorAll('script')
        .map((s) => s.text)
        .join('\n');
    final update = RegExp(
      r'''updateseccode\(['"]([A-Za-z0-9]+)['"],[\s\S]*?,\s*['"]([A-Za-z0-9_:]+)['"]\)''',
    ).firstMatch(script);
    Uri? captcha;
    if (update != null) {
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
      hidden['seccodehash'] = update[1]!;
      hidden['seccodemodid'] = update[2]!;
    }
    if (captcha == null && form.querySelector('[id^="seccode_"]') != null) {
      throw const CatalogFailure('未能识别网站验证码，请重新加载');
    }
    return SiteForm(
      owner: owner,
      revision: revision,
      page: page.uri,
      action: page.uri.resolve(form.attributes['action']!),
      kind: kind,
      hidden: hidden,
      fields: fields,
      captchaScript: captcha,
    );
  }

  static SiteProfile profile(JavbusPage page, String uid) {
    if (!JavbusClient.isSiteUri(page.uri) ||
        page.uri.path != '/forum/home.php' ||
        page.uri.queryParameters['mod'] != 'space' ||
        page.uri.queryParameters['uid'] != uid) {
      throw const CatalogFailure('空间资料与目标用户不匹配');
    }
    JavbusForumParser.check(page);
    final root = page.document.querySelector('.u_profile');
    if (root == null) throw const CatalogFailure('当前会话无法读取此用户资料');
    final heading = root.querySelector('h2')?.clone(true);
    for (final child in heading?.querySelectorAll('span,img') ?? <Element>[]) {
      child.remove();
    }
    final name = text(heading);
    if (name.isEmpty) throw const CatalogFailure('无法识别用户资料');
    final fields = <String, String>{};
    for (final li in root.querySelectorAll('li')) {
      final em = li.querySelector('em');
      if (em == null) continue;
      final label = text(em).replaceAll(RegExp(r'[:：]$'), '');
      if (label.isEmpty ||
          RegExp(r'好友|記錄|记录|日誌|日志|相冊|相册|訪客|访客').hasMatch(label)) {
        continue;
      }
      final clone = li.clone(true);
      for (final e in clone.querySelectorAll('em')) {
        e.remove();
      }
      final value = text(clone);
      if (value.isNotEmpty) fields[label] = value;
    }
    final avatar = JavbusForumParser.mediaUri(
      page.uri,
      page.document.querySelector('.avt img')?.attributes['src'],
    )?.toString();
    return SiteProfile(uid, name, fields, avatar: avatar);
  }

  static SiteTable table(JavbusPage page, {bool permissions = false}) {
    JavbusForumParser.check(page);
    final d = page.document;
    final tables = d.querySelectorAll('#ct table');
    if (permissions) {
      final labelTable = tables
          .where(
            (e) => e.classes.contains('tdat') && !e.classes.contains('tfx'),
          )
          .firstOrNull;
      final own = tables.where((e) => e.classes.contains('tfx')).firstOrNull;
      if (labelTable == null || own == null) {
        throw const CatalogFailure('未能读取当前用户组权限');
      }
      final labels = labelTable.querySelectorAll('tr'),
          values = own.querySelectorAll('tr');
      final rows = <List<String>>[];
      for (var i = 0; i < labels.length && i < values.length; i++) {
        final label = text(labels[i]);
        var value = text(values[i]);
        if (value.isEmpty) {
          final img = values[i].querySelector('img');
          final src = img?.attributes['src'] ?? '';
          value = src.contains('data_valid') || src.contains('yes')
              ? '允许'
              : src.contains('data_invalid') || src.contains('no')
              ? '不允许'
              : img?.attributes['alt'] ?? '';
        }
        if (label.isNotEmpty) {
          rows.add([label, value.isEmpty ? '网站未提供' : value]);
        }
      }
      return SiteTable(['权限', '当前用户组'], rows);
    }
    final table =
        tables.where((t) => t.classes.contains('dt')).firstOrNull ??
        tables.firstOrNull;
    if (table == null) throw const CatalogFailure('网站未返回可识别的记录');
    final rows = <List<String>>[], headers = <String>[];
    for (final tr in table.querySelectorAll('tr')) {
      if (tr.querySelector('.emp') != null) continue;
      final cells = tr.children
          .where((e) => {'th', 'td'}.contains(e.localName))
          .map(text)
          .toList();
      if (cells.isEmpty) continue;
      if (headers.isEmpty && tr.querySelector('th') != null) {
        headers.addAll(cells);
      } else {
        rows.add(cells);
      }
    }
    if (rows.isEmpty &&
        table.querySelector('.emp') == null &&
        headers.isEmpty) {
      throw const CatalogFailure('无法确认记录为空');
    }
    final next = d.querySelector('.pg a.nxt')?.attributes['href'];
    final uri = next == null || next.startsWith('javascript:')
        ? null
        : page.uri.resolve(next);
    if (uri != null &&
        (!JavbusClient.isSiteUri(uri) ||
            uri.path != page.uri.path ||
            uri.queryParameters['mod'] != page.uri.queryParameters['mod'] ||
            !uri.queryParameters.keys.every(
              (k) => {'mod', 'ac', 'op', 'suboperation', 'page'}.contains(k),
            ) ||
            int.tryParse(uri.queryParameters['page'] ?? '') !=
                (int.tryParse(page.uri.queryParameters['page'] ?? '1') ?? 1) +
                    1 ||
            uri.queryParameters['ac'] != page.uri.queryParameters['ac'] ||
            uri.queryParameters['op'] != page.uri.queryParameters['op'] ||
            uri.queryParameters['suboperation'] !=
                page.uri.queryParameters['suboperation'])) {
      throw const CatalogFailure('记录下一页超出当前类别');
    }
    return SiteTable(
      headers,
      rows,
      next: uri,
      serverTime: page.serverTime,
      timeOffset: timeOffset(page),
    );
  }
}

class SiteAccountRepository {
  const SiteAccountRepository(this.auth);
  final AuthRepository auth;
  Uri uri(String query) => Uri.parse('$javbusOrigin/forum/home.php?$query');
  Future<JavbusPage> read(Uri target) async {
    await auth.requireForumSession();
    final ticket = auth.revision;
    final result = await auth.client.get(target);
    auth.check(ticket);
    return result;
  }

  Future<SiteProfile> profile(String uid) async {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(uid)) {
      throw const CatalogFailure('用户标识无效');
    }
    return SiteAccountParser.profile(
      await read(uri('mod=space&uid=$uid&do=profile')),
      uid,
    );
  }

  Future<SiteForm> form(String kind, {String? group}) async {
    final target = switch (kind) {
      'profile' => uri('mod=spacecp&ac=profile&op=${group ?? 'base'}'),
      'security' => uri('mod=spacecp&ac=profile&op=password'),
      'privacy' => uri('mod=spacecp&ac=privacy&op=${group ?? 'base'}'),
      'avatar' => uri('mod=spacecp&ac=avatar'),
      _ => throw const CatalogFailure('账号表单类型无效'),
    };
    final page = await read(target);
    return SiteAccountParser.form(page, kind, auth.user!.owner, auth.revision);
  }

  Future<List<SiteField>> district(
    SiteForm form,
    SiteField changed,
    Map<String, String> values,
  ) async {
    auth.check(form.revision);
    final config = changed.district;
    if (config == null || form.kind != 'profile') {
      throw const CatalogFailure('地区选项不可用');
    }
    String id(int index) {
      if (index >= config.change || index >= config.names.length) return '0';
      final field = form.fields
          .where((f) => f.name == config.names[index])
          .firstOrNull;
      final value = field?.districtIds[values[field.name]] ?? '0';
      if (!RegExp(r'^\d+$').hasMatch(value)) {
        throw const CatalogFailure('地区标识异常');
      }
      return value;
    }

    final target = uri('mod=misc&ac=ajax&op=district').replace(
      queryParameters: {
        'mod': 'misc',
        'ac': 'ajax',
        'op': 'district',
        'container': config.container,
        'containertype': config.names.first.startsWith('reside')
            ? 'reside'
            : 'birth',
        for (var i = 0; i < config.names.length; i++)
          ['province', 'city', 'district', 'community'][i]: config.names[i],
        'pid': id(0),
        'cid': id(1),
        'did': id(2),
        'coid': id(3),
        'level': '${config.level}',
        'handlekey': config.container,
        'inajax': '1',
      },
    );
    final page = await read(target);
    final fragment =
        JavbusForumWriteParser.document(page).body?.innerHtml ?? '';
    final document = html.parse(
      '<form method="post" action="${form.action}"><input type="hidden" name="formhash" value="local-placeholder">$fragment</form>',
    );
    final result = SiteAccountParser.form(
      JavbusPage(form.page, 200, document),
      form.kind,
      form.owner,
      form.revision,
    ).fields;
    if (result.isEmpty || result.any((f) => !config.names.contains(f.name))) {
      throw const CatalogFailure('网站返回的地区选项无法确认');
    }
    return result;
  }

  Future<Uint8List?> captcha(SiteForm form) async {
    auth.check(form.revision);
    if (form.captchaScript == null) return null;
    final p = await auth.client.get(form.captchaScript!, referer: form.page);
    return auth.client.image(
      JavbusAuthParser.captchaImage(p),
      referer: form.page,
    );
  }

  Future<SiteForm?> submit(
    SiteForm f,
    Map<String, String> values, {
    String captcha = '',
  }) async {
    auth.check(f.revision);
    if (f.used ||
        auth.user?.owner != f.owner ||
        !SiteAccountParser.formAction(f.action, f.kind)) {
      throw const CatalogFailure('表单已失效，请重新加载');
    }
    final data = <String, String>{...f.hidden};
    for (final field in f.fields) {
      final value = values[field.name] ?? field.value;
      if (field.required && value.trim().isEmpty) {
        throw CatalogFailure('请填写${field.label}');
      }
      if (field.maxLength != null && value.length > field.maxLength!) {
        throw CatalogFailure('${field.label}超出网站字数限制');
      }
      if (field.options.isNotEmpty && !field.options.containsKey(value)) {
        throw CatalogFailure('${field.label}选项已失效');
      }
      if (field.type != 'checkbox' || value.isNotEmpty) {
        data[field.name] = value;
      }
    }
    if (f.kind == 'profile') {
      final y = int.tryParse(data['birthyear'] ?? '') ?? 0,
          m = int.tryParse(data['birthmonth'] ?? '') ?? 0,
          d = int.tryParse(data['birthday'] ?? '') ?? 0;
      if (y > 0 && m > 0 && d > 0) {
        final date = DateTime(y, m, d);
        if (date.year != y || date.month != m || date.day != d) {
          throw const CatalogFailure('生日日期无效');
        }
      }
    }
    if (f.kind == 'security') {
      if (data['oldpassword']?.isNotEmpty != true) {
        throw const CatalogFailure('请填写旧密码');
      }
      if (data['newpassword'] != data['newpassword2']) {
        throw const CatalogFailure('两次新密码不一致');
      }
      if ((data['questionidnew'] ?? '').isNotEmpty &&
          data['questionidnew'] != '0' &&
          data['answernew']?.isNotEmpty != true) {
        throw const CatalogFailure('请填写安全提问答案');
      }
    }
    if (f.captchaScript != null) {
      if (captcha.trim().isEmpty) throw const CatalogFailure('请填写验证码');
      data['seccodeverify'] = captcha.trim();
    }
    f.used = true;
    JavbusPage response;
    try {
      response = await auth.client.post(f.action, data, referer: f.page);
    } catch (_) {
      throw const SiteMutationFailure(
        '提交结果尚未确认，请先核对网站状态，勿重复提交',
        uncertain: true,
      );
    }
    auth.check(f.revision);
    final document = SiteAccountParser.document(response);
    final message = JavbusForumWriteParser.message(document);
    final script = document
        .querySelectorAll('script')
        .map((e) => e.text)
        .join('\n');
    final profileError = RegExp(
      r"""parent\.show_error\(\s*['"]([a-zA-Z0-9_]+)['"]\s*,\s*['"]([^'"\r\n]*)['"]""",
    ).firstMatch(script);
    if (profileError != null) {
      final label =
          f.fields.where((e) => e.name == profileError[1]).firstOrNull?.label ??
          '资料';
      throw CatalogFailure(
        '网站未保存$label${profileError[2]!.isEmpty ? '' : '：${profileError[2]}'}',
      );
    }
    if (message != null && SiteAccountParser.rejected(message)) {
      throw CatalogFailure(message);
    }
    final profileAck = RegExp(
      r"""parent\.show_success\(\s*['"]([^'"\r\n]*)['"]\s*\)""",
    ).hasMatch(script);
    final redirected =
        f.kind == 'privacy' &&
        response.writeRedirected &&
        SiteAccountParser.formAction(response.uri, f.kind);
    if (!profileAck &&
        !redirected &&
        (message == null || !RegExp(r'成功|已保存|已更新|已修改').hasMatch(message))) {
      if (message != null) throw CatalogFailure(message);
      throw const SiteMutationFailure(
        '网站未返回可确认的保存结果，请先重新读取核对',
        uncertain: true,
      );
    }
    if (f.kind != 'security') {
      final fresh = SiteAccountParser.form(
        await auth.client.get(f.page),
        f.kind,
        f.owner,
        f.revision,
      );
      auth.check(f.revision);
      for (final field in fresh.fields) {
        if (field.secret || !values.containsKey(field.name)) continue;
        if ((values[field.name] ?? '').replaceAll('\r', '').trim() !=
            field.value.replaceAll('\r', '').trim()) {
          throw const SiteMutationFailure(
            '网站已响应，但部分字段尚未核对一致，请重新读取后确认',
            uncertain: true,
          );
        }
      }
      return fresh;
    }
    return null;
  }

  Future<SiteTable> credits(String kind, {Uri? next}) async {
    final target =
        next ??
        uri(switch (kind) {
          'rules' => 'mod=spacecp&ac=credit&op=rule',
          'rewards' =>
            'mod=spacecp&ac=credit&op=log&suboperation=creditrulelog',
          'permissions' => 'mod=spacecp&ac=usergroup',
          _ => 'mod=spacecp&ac=credit&op=log',
        });
    final expected = Uri.parse('https://www.javbus.com/forum/home.php').replace(
      queryParameters: switch (kind) {
        'permissions' => {'mod': 'spacecp', 'ac': 'usergroup'},
        'rules' => {'mod': 'spacecp', 'ac': 'credit', 'op': 'rule'},
        'rewards' => {
          'mod': 'spacecp',
          'ac': 'credit',
          'op': 'log',
          'suboperation': 'creditrulelog',
        },
        'records' => {'mod': 'spacecp', 'ac': 'credit', 'op': 'log'},
        _ => throw const CatalogFailure('记录类别无效'),
      },
    );
    if (!JavbusClient.isSiteUri(target) ||
        target.path != '/forum/home.php' ||
        !target.queryParameters.keys.every(
          (k) => k == 'page' || expected.queryParameters.containsKey(k),
        ) ||
        expected.queryParameters.entries.any(
          (e) => target.queryParameters[e.key] != e.value,
        )) {
      throw const CatalogFailure('记录地址无效');
    }
    return SiteAccountParser.table(
      await read(target),
      permissions: kind == 'permissions',
    );
  }
}
