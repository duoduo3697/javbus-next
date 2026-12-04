import '../../shared/data/catalog.dart';
import '../library/javbus_client.dart';
import 'auth_models.dart';

abstract final class JavbusAuthParser {
  static List<Uri> catalogCallbacks(JavbusPage page) {
    final result = <Uri>{};
    for (final match in RegExp(
      r'''<script\b[^>]*\bsrc\s*=\s*['"]([^'"]+)''',
      caseSensitive: false,
    ).allMatches(page.source ?? page.document.outerHtml)) {
      var uri = page.uri.resolve(match.group(1)!.replaceAll('&amp;', '&'));
      if (uri.scheme == 'http' &&
          uri.host == 'www.javbus.com' &&
          uri.port == 80 &&
          uri.userInfo.isEmpty) {
        uri = uri.replace(scheme: 'https', port: 443);
      }
      if (JavbusClient.isSiteUri(uri) &&
          uri.path == '/api/uc.php' &&
          uri.queryParameters['code']?.isNotEmpty == true &&
          uri.queryParameters['time']?.isNotEmpty == true) {
        result.add(uri);
        // The site can emit a batch of UCenter callbacks. Keep request work
        // bounded; the caller stops as soon as the catalog cookie is confirmed.
        if (result.length == 64) break;
      }
    }
    return result.toList();
  }

  static LoginChallenge login(JavbusPage page) {
    final form = page.document.querySelector('form[id^="loginform"]');
    final raw = form?.attributes['action'];
    if (page.status != 200 || form == null || raw == null) {
      throw const CatalogFailure('未能读取登录表单，请刷新重试');
    }
    final action = page.uri.resolve(raw);
    if (!JavbusClient.isSiteUri(action) ||
        action.path != '/forum/member.php' ||
        action.queryParameters['action'] != 'login') {
      throw const CatalogFailure('登录地址异常');
    }
    final fields = <String, String>{};
    for (final input in form.querySelectorAll('input[type="hidden"][name]')) {
      final name = input.attributes['name']!;
      if ([
        'formhash',
        'referer',
        'seccodehash',
        'seccodemodid',
        'handlekey',
      ].contains(name)) {
        fields[name] = input.attributes['value'] ?? '';
      }
    }
    if (fields['formhash']?.isNotEmpty != true) {
      throw const CatalogFailure('登录表单已失效，请刷新');
    }
    final script =
        form.querySelector('script[id^="seccodejs"]') ??
        page.document.querySelector('script[id^="seccodejs"]');
    final src = script?.attributes['src'];
    var captcha = src == null ? null : page.uri.resolve(src);
    if (captcha == null) {
      final source = form
          .querySelectorAll('script')
          .map((e) => e.text)
          .join('\n');
      final update = RegExp(
        r'''updateseccode\(['"]([A-Za-z0-9]+)['"],[\s\S]*?,\s*['"](member::logging)['"]\)''',
      ).firstMatch(source);
      if (update != null) {
        captcha = page.uri
            .resolve('misc.php')
            .replace(
              queryParameters: {
                'mod': 'seccode',
                'action': 'update',
                'idhash': update.group(1)!,
                'modid': update.group(2)!,
              },
            );
      }
      if (captcha == null &&
          page.document.querySelector('[id^="seccode_"]') != null) {
        throw const CatalogFailure('未能读取验证码协议，请刷新登录表单');
      }
    }
    if (captcha != null &&
        (!JavbusClient.isSiteUri(captcha) ||
            captcha.path != '/forum/misc.php' ||
            captcha.queryParameters['mod'] != 'seccode')) {
      throw const CatalogFailure('验证码地址异常');
    }
    if (captcha != null) {
      fields['seccodehash'] ??= captcha.queryParameters['idhash'] ?? '';
      fields['seccodemodid'] ??=
          captcha.queryParameters['modid'] ?? 'member::logging';
    }
    return LoginChallenge(
      page: page.uri,
      action: action,
      fields: fields,
      questions: {
        for (final o in form.querySelectorAll(
          'select[name="questionid"] option',
        ))
          o.attributes['value'] ?? '0': o.text.trim(),
      },
      captchaScript: captcha,
    );
  }

  static Uri captchaImage(JavbusPage script) {
    // Read the fixed image URL embedded in Discuz's update script; never eval it.
    final raw = script.source ?? '';
    final match = RegExp(
      r'''src=\\?["'](misc\.php\?mod=seccode&update=[^"'<>\s\\]+)''',
    ).firstMatch(raw);
    if (match == null) throw const CatalogFailure('验证码格式已变化，请刷新');
    final uri = script.uri.resolve(match.group(1)!.replaceAll('&amp;', '&'));
    if (!JavbusClient.isSiteUri(uri) ||
        uri.path != '/forum/misc.php' ||
        uri.queryParameters['mod'] != 'seccode') {
      throw const CatalogFailure('验证码地址异常');
    }
    return uri;
  }

  static SiteUser? user(JavbusPage page) {
    final um = page.document.querySelector('#um');
    final links = (um ?? page.document.body ?? page.document.documentElement!)
        .querySelectorAll('a[href]');
    final script = page.document
        .querySelectorAll('script')
        .map((s) => s.text)
        .join('\n');
    final declaredUid = RegExp(r'''\bdiscuz_uid\s*=\s*['"]([0-9]+)['"]''')
        .firstMatch(script)
        ?.group(1);
    if (declaredUid == '0') return null;
    final logout = links
        .where((a) => a.attributes['href']!.contains('action=logout'))
        .firstOrNull;
    if (logout == null) {
      if (um != null ||
          page.document.querySelector('form[id^="loginform"],#lsform') !=
              null ||
          links.any((a) => a.attributes['href']!.contains('action=login'))) {
        return null;
      }
      throw const CatalogFailure('无法确认网站登录状态，请重试');
    }
    for (final a in links) {
      final uri = page.uri.resolve(a.attributes['href']!);
      final uid =
          uri.queryParameters['uid'] ??
          RegExp(r'space-uid-([0-9]+)').firstMatch(uri.path)?.group(1);
      final name = a.text.trim();
      if (uid == null ||
          !RegExp(r'^[1-9][0-9]*$').hasMatch(uid) ||
          (declaredUid != null && uid != declaredUid) ||
          (um == null && declaredUid == null) ||
          name.isEmpty) {
        continue;
      }
      final exit = page.uri.resolve(logout.attributes['href']!);
      if (!JavbusClient.isSiteUri(uri) ||
          !JavbusClient.isSiteUri(exit) ||
          exit.path != '/forum/member.php') {
        continue;
      }
      return SiteUser(
        uid: uid,
        name: name,
        logout: exit,
        group: page.document.querySelector('#g_upmine')?.text.trim(),
      );
    }
    if (declaredUid != null && RegExp(r'^[1-9][0-9]*$').hasMatch(declaredUid)) {
      final exit = page.uri.resolve(logout.attributes['href']!);
      if (JavbusClient.isSiteUri(exit) && exit.path == '/forum/member.php') {
        return SiteUser(
          uid: declaredUid,
          name: 'UID $declaredUid',
          logout: exit,
        );
      }
    }
    throw const CatalogFailure('无法识别网站账号，请重试');
  }

  static String loginFailure(JavbusPage response) {
    final raw =
        '${response.document.body?.text ?? ''} ${response.source ?? ''}';
    if (RegExp(r'驗證碼|验证码|seccode').hasMatch(raw)) return '验证码不正确或已失效，请刷新后重试';
    if (RegExp(r'密碼|密码|password').hasMatch(raw)) return '账号、密码或安全提问不正确，请核对后重试';
    if (RegExp(r'次數|次数|稍後|稍后|多次|頻繁|频繁').hasMatch(raw)) return '登录尝试过于频繁，请稍后重试';
    return '登录未成功，请核对账号、密码及安全提问后重试';
  }
}
