import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_avatar_repository.dart';
import 'package:jnext/shared/data/catalog.dart';

import 'javbus_test.dart' show FixtureAdapter, body;
import 'remaining_protocol_test.dart' show authenticated;

// Synthetic examples; the explicitly marked success-only receipt below was
// observed live and contains no account data or authorization parameters.
const messageSuccess =
    '<script>window.parent.postMessage("success", "*");</script>';
const avatarForm = '''
<form id="avatarform" method="post" enctype="multipart/form-data">
<input type="hidden" name="formhash" value="fixture-token">
<input type="hidden" name="avatar1" value="">
</form>
<script>var camera = "http://uc.example.test/uc/images/camera.swf?inajax=1&input=fixture%2Btoken&agent=fixture";</script>
''';
const avatarProfile = '''
<div class="u_profile"><h2>虚构用户</h2></div>
<div class="avt"><img src="https://uc.example.test/uc/avatar.php?uid=123"></div>
''';
final action = Uri.parse(
  'https://uc.example.test/uc/index.php?m=user&a=rectavatar&base64=yes&input=fixture',
);
final variants = {
  'avatar1': Uint8List.fromList([255, 216, 255, 224]),
  'avatar2': Uint8List.fromList([255, 216, 255, 225]),
  'avatar3': Uint8List.fromList([255, 216, 255, 226]),
};

class UploadAdapter implements HttpClientAdapter {
  UploadAdapter(this.response, {this.status = 200, this.onRequest});
  final String response;
  final int status;
  final void Function()? onRequest;
  final requests = <RequestOptions>[];
  String? wireBody;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    wireBody = utf8.decode(bytes);
    onRequest?.call();
    return body(response, status: status);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('prepares same UCenter operation with live hidden fields and encoded authorization', () async {
    final adapter = FixtureAdapter(
      (r) => body(
        r.uri.queryParameters['mod'] == 'space' ? avatarProfile : avatarForm,
      ),
    );
    final auth = await authenticated(adapter);
    addTearDown(auth.dispose);
    final form = await prepareAvatar(SiteAccountRepository(auth));
    expect(form.action.scheme, 'https');
    expect(form.action.host, 'uc.example.test');
    expect(form.action.path, '/uc/index.php');
    expect(form.action.queryParameters['input'], 'fixture+token');
    expect(form.action.queryParameters['m'], 'user');
    expect(form.action.queryParameters['a'], 'rectavatar');
    expect(form.action.queryParameters['base64'], 'yes');
    expect(form.action.queryParameters.containsKey('inajax'), false);
    expect(form.fields['formhash'], 'fixture-token');
    expect(form.owner, auth.user!.owner);
    expect(adapter.calls.every((r) => r.method == 'GET'), true);
  });

  test(
    'cannot bind authorization from an old account page to a new session',
    () async {
      late AuthRepository auth;
      final adapter = FixtureAdapter((_) {
        auth.revision++;
        return body(avatarForm);
      });
      auth = await authenticated(adapter);
      addTearDown(auth.dispose);
      await expectLater(
        prepareAvatar(SiteAccountRepository(auth)),
        throwsA(isA<CatalogFailure>()),
      );
      expect(adapter.calls.length, 1);
    },
  );

  test('accepts postMessage receipts and legacy XML/callback receipts', () {
    for (final source in [
      messageSuccess,
      // Actual UCenter response, 2026-12-02; surrounding CRLF is immaterial.
      "<script>window.parent.postMessage('success','*');</script>",
      "<script>parent.postMessage( 'success', 'https://www.javbus.com' );</script>",
      "<script>parent.rectAvatarDone( 'success' );</script>",
      "rectAvatarDone('success')",
      '<?xml version="1.0"?><root><face success="1"/></root>',
    ]) {
      expect(
        parseAvatarUploadReceipt(source),
        AvatarUploadReceipt.accepted,
        reason: source,
      );
    }
    for (final source in [
      '<script>window.parent.postMessage("failure", "*");</script>',
      '<root><face success="0"/></root>',
    ]) {
      expect(parseAvatarUploadReceipt(source), AvatarUploadReceipt.rejected);
    }
  });

  test('HTTP content must contain an actual unambiguous receipt', () {
    for (final source in [
      'success',
      '<p>上传成功</p>',
      '<script>const example = "rectAvatarDone(\'success\')";</script>',
      '<script>// parent.rectAvatarDone("success");</script>',
      '<script>function rectAvatarDone(res) { if(res == "success") {} }</script>',
      '<script>parent.postMessage("not-success", "*");</script>',
      '<script>parent.postMessage("success", "https://other.test");</script>',
      '<pre>&lt;face success="1"&gt;</pre>',
      '<!-- <face success="1"/> -->',
      '$messageSuccess<script>parent.postMessage("failure", "*");</script>',
    ]) {
      expect(
        parseAvatarUploadReceipt(source),
        AvatarUploadReceipt.unknown,
        reason: source,
      );
    }
  });

  test(
    'uploads multipart base64 and hidden fields without main-site cookies',
    () async {
      final mainAdapter = FixtureAdapter(
        (_) => body('read failed', status: 503),
      );
      final auth = await authenticated(mainAdapter);
      addTearDown(auth.dispose);
      final adapter = UploadAdapter(messageSuccess);
      final form = AvatarUploadForm(auth.user!.owner, auth.revision, action, {
        'formhash': 'fixture-token',
        'avatar1': 'old-value',
      });
      await sendAvatar(
        SiteAccountRepository(auth),
        form,
        variants,
        transport: Dio()..httpClientAdapter = adapter,
      );
      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.uri, action);
      expect(request.contentType, startsWith('multipart/form-data; boundary='));
      expect(request.followRedirects, false);
      expect(
        request.headers.keys.map((e) => e.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(request.headers['Origin'], 'https://www.javbus.com');
      expect(request.headers['Referer'], 'https://www.javbus.com/');
      expect(
        adapter.wireBody,
        contains('name="formhash"\r\n\r\nfixture-token'),
      );
      for (final key in variants.keys) {
        expect(
          adapter.wireBody,
          contains('name="$key"\r\n\r\n${base64Encode(variants[key]!)}'),
        );
      }
      expect(adapter.wireBody, isNot(contains('old-value')));
      // Acceptance must survive a subsequent page outage or old cached image.
      expect(mainAdapter.calls, isEmpty);
      expect(form.used, true);
      await expectLater(
        sendAvatar(SiteAccountRepository(auth), form, variants),
        throwsA(isA<CatalogFailure>()),
      );
      expect(adapter.requests.length, 1);
    },
  );

  test(
    'unknown, failure and non-200 replies never report acceptance or replay',
    () async {
      final auth = await authenticated(FixtureAdapter((_) => body('')));
      addTearDown(auth.dispose);
      for (final response in [
        (text: '<html>unknown</html>', status: 200, uncertain: true),
        (text: messageSuccess, status: 503, uncertain: true),
        (text: messageSuccess, status: 302, uncertain: true),
        (
          text: '<script>parent.postMessage("failure", "*");</script>',
          status: 200,
          uncertain: false,
        ),
      ]) {
        final adapter = UploadAdapter(response.text, status: response.status);
        final form = AvatarUploadForm(
          auth.user!.owner,
          auth.revision,
          action,
          {},
        );
        await expectLater(
          sendAvatar(
            SiteAccountRepository(auth),
            form,
            variants,
            transport: Dio()..httpClientAdapter = adapter,
          ),
          throwsA(
            isA<SiteMutationFailure>().having(
              (e) => e.uncertain,
              'uncertain',
              response.uncertain,
            ),
          ),
        );
        expect(form.used, true);
        expect(adapter.requests.length, 1);
      }
    },
  );

  test(
    'account changes before or during upload cannot accept a stale result',
    () async {
      final auth = await authenticated(FixtureAdapter((_) => body('')));
      addTearDown(auth.dispose);
      var form = AvatarUploadForm(auth.user!.owner, auth.revision, action, {});
      auth.revision++;
      final unused = UploadAdapter(messageSuccess);
      await expectLater(
        sendAvatar(
          SiteAccountRepository(auth),
          form,
          variants,
          transport: Dio()..httpClientAdapter = unused,
        ),
        throwsA(isA<CatalogFailure>()),
      );
      expect(unused.requests, isEmpty);
      form = AvatarUploadForm(auth.user!.owner, auth.revision, action, {});
      final adapter = UploadAdapter(
        messageSuccess,
        onRequest: () => auth.revision++,
      );
      await expectLater(
        sendAvatar(
          SiteAccountRepository(auth),
          form,
          variants,
          transport: Dio()..httpClientAdapter = adapter,
        ),
        throwsA(isA<CatalogFailure>()),
      );
      expect(adapter.requests.length, 1);
    },
  );
}
