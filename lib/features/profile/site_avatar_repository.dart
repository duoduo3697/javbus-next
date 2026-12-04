import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

import '../../shared/data/catalog.dart';
import '../library/javbus_client.dart';
import 'site_account.dart';

class AvatarUploadForm {
  AvatarUploadForm(this.owner, this.revision, this.action, this.fields);
  final String owner;
  final int revision;
  final Uri action;
  final Map<String, String> fields;
  bool used = false;
}

Future<AvatarUploadForm> prepareAvatar(SiteAccountRepository repo) async {
  await repo.auth.requireSession();
  final owner = repo.auth.user!;
  final revision = repo.auth.revision;
  final p = await repo.read(repo.uri('mod=spacecp&ac=avatar'));
  repo.auth.check(revision);
  final profile = await repo.profile(owner.uid);
  repo.auth.check(revision);
  final raw = RegExp(
    r'''https?://[^\s'"<>\\]+/images/camera\.swf\?[^\s'"<>\\]+''',
  ).firstMatch(p.source ?? '')?[0];
  if (raw == null || profile.avatar == null) {
    throw const CatalogFailure('网站未提供可验证的头像上传入口');
  }
  var camera = Uri.parse(raw.replaceAll('&amp;', '&'));
  if (camera.scheme == 'http') {
    camera = camera.replace(scheme: 'https', port: 443);
  }
  final host = Uri.parse(profile.avatar!).host;
  if (camera.host != host ||
      camera.scheme != 'https' ||
      camera.port != 443 ||
      camera.userInfo.isNotEmpty ||
      !camera.path.endsWith('/images/camera.swf') ||
      camera.queryParameters['input']?.isNotEmpty != true) {
    throw const CatalogFailure('头像上传地址无法确认');
  }
  final action = camera.replace(
    path: camera.path.replaceFirst(RegExp(r'images/camera\.swf$'), 'index.php'),
    queryParameters: {...camera.queryParameters}
      ..remove('inajax')
      ..addAll({'m': 'user', 'a': 'rectavatar', 'base64': 'yes'}),
  );
  final form = p.document.querySelector('#avatarform');
  if (form == null ||
      form.attributes['method']?.toLowerCase() != 'post' ||
      form.attributes['enctype']?.toLowerCase() != 'multipart/form-data') {
    throw const CatalogFailure('网站头像表单无法确认');
  }
  final fields = <String, String>{};
  for (final e in form.querySelectorAll('input[type="hidden"][name]')) {
    fields[e.attributes['name']!] = e.attributes['value'] ?? '';
  }
  return AvatarUploadForm(owner.owner, revision, action, fields);
}

enum AvatarUploadReceipt { accepted, rejected, unknown }

/// Read a receipt without executing returned JavaScript. Match complete calls,
/// so an echoed example, comment or function definition is not a success receipt.
AvatarUploadReceipt parseAvatarUploadReceipt(String source) {
  final document = html.parse(source);
  final outcomes = <AvatarUploadReceipt>{};
  for (final face in document.querySelectorAll('face[success]')) {
    switch (face.attributes['success']) {
      case '1':
        outcomes.add(AvatarUploadReceipt.accepted);
      case '0':
        outcomes.add(AvatarUploadReceipt.rejected);
    }
  }
  final callback = RegExp(
    r'''^(?:(?:window\.)?parent\.)?rectAvatarDone\(\s*(['"])(success|failure)\1\s*\)\s*;?$''',
  );
  final message = RegExp(
    r'''^(?:window\.)?parent\.postMessage\(\s*(['"])(success|failure)\1\s*,\s*(['"])(?:\*|https://www\.javbus\.com/?)\3\s*\)\s*;?$''',
  );
  final scripts = document.querySelectorAll('script');
  for (final script
      in scripts.isEmpty
          ? [source.trim()]
          : scripts.map((e) => e.text.trim())) {
    final result = callback.firstMatch(script) ?? message.firstMatch(script);
    if (result != null) {
      outcomes.add(
        result[2] == 'success'
            ? AvatarUploadReceipt.accepted
            : AvatarUploadReceipt.rejected,
      );
    }
  }
  return outcomes.length == 1 ? outcomes.single : AvatarUploadReceipt.unknown;
}

Future<void> sendAvatar(
  SiteAccountRepository repo,
  AvatarUploadForm form,
  Map<String, Uint8List> variants, {
  Dio? transport,
}) async {
  repo.auth.check(form.revision);
  if (form.owner != repo.auth.user?.owner || form.used) {
    throw const CatalogFailure('头像表单已失效');
  }
  if (!{
    'avatar1',
    'avatar2',
    'avatar3',
  }.every((k) => variants[k]?.isNotEmpty == true)) {
    throw const CatalogFailure('头像图片准备失败');
  }
  form.used = true;
  final dio = transport ?? Dio();
  dio.options = BaseOptions(
    connectTimeout: const Duration(seconds: 12),
    sendTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 20),
    followRedirects: false,
    validateStatus: (_) => true,
    responseType: ResponseType.plain,
  );
  try {
    final response = await dio.postUri<String>(
      form.action,
      data: FormData.fromMap({
        ...form.fields,
        for (final key in ['avatar1', 'avatar2', 'avatar3'])
          key: base64Encode(variants[key]!),
      }),
      options: Options(
        headers: {'Origin': javbusOrigin, 'Referer': '$javbusOrigin/'},
      ),
    );
    repo.auth.check(form.revision);
    final receipt = parseAvatarUploadReceipt(response.data ?? '');
    if (response.statusCode == 200 && receipt == AvatarUploadReceipt.rejected) {
      throw const SiteMutationFailure('网站返回头像上传失败，请重新读取后再试');
    }
    if (response.statusCode != 200 || receipt != AvatarUploadReceipt.accepted) {
      throw const SiteMutationFailure(
        '网站未确认头像更新成功，请先重新读取头像核对',
        uncertain: true,
      );
    }
  } on DioException {
    throw const SiteMutationFailure(
      '头像提交结果未确认，请先重新读取头像，勿重复上传',
      uncertain: true,
    );
  } finally {
    dio.close(force: true);
  }
}
