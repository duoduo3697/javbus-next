import 'dart:io';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../shared/data/catalog.dart';
import '../../shared/data/site_cookie_jar.dart';

const javbusOrigin = 'https://www.javbus.com';

class JavbusPage {
  const JavbusPage(
    this.uri,
    this.status,
    this.document, {
    this.source,
    this.owner,
    this.favoriteRevision = 0,
    this.serverTime,
    this.writeRedirected = false,
  });
  final Uri uri;
  final DateTime? serverTime;
  final bool writeRedirected;
  final int status;
  final Document document;
  // Table-row AJAX fragments lose their structure when parsed as a full page.
  final String? source;
  final String? owner;
  final int favoriteRevision;
}

/// Site-only transport. Cookie persistence and account ownership belong to auth.
class JavbusClient {
  // Keep the main session's own connections across short reading pauses.
  // Login challenges and public images still use separate default transports.
  factory JavbusClient.forSession() => JavbusClient(
    dio: Dio()
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () =>
            HttpClient()..idleTimeout = const Duration(seconds: 12),
      ),
  );

  JavbusClient({Dio? dio, DefaultCookieJar? cookies})
    : _dio = dio ?? Dio(),
      _cookies = SiteCookieJar(cookies) {
    _dio.options = BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: false,
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
      headers: {HttpHeaders.acceptLanguageHeader: 'zh-CN,zh;q=0.9'},
    );
  }
  final Dio _dio;
  DefaultCookieJar _cookies;
  DefaultCookieJar get cookies => _cookies;
  Future<void> Function()? onCookiesChanged;
  Future<void> Function()? onLoginRequired;
  String? accountOwner;
  int favoriteRevision = 0;
  int favoriteWrites = 0;
  final _pending = <CancelToken>{};
  int _epoch = 0;
  int get sessionRevision => _epoch;
  void replaceCookies(DefaultCookieJar cookies, {String? owner}) {
    _epoch++;
    favoriteRevision++;
    for (final token in _pending.toList()) {
      token.cancel();
    }
    _cookies = SiteCookieJar(cookies);
    accountOwner = owner;
  }

  static bool isSiteUri(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == 'www.javbus.com' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty;

  Future<JavbusPage> get(
    Uri uri, {
    Uri? referer,
    bool allowLogin = false,
    MovieRange? movieRange,
    CancelToken? cancelToken,
  }) => _request(
    uri,
    referer: referer,
    allowLogin: allowLogin,
    movieRange: movieRange,
    cancelToken: cancelToken,
  );
  Future<JavbusPage> post(
    Uri uri,
    Map<String, String> data, {
    required Uri referer,
    bool allowLogin = false,
  }) => _request(uri, data: data, referer: referer, allowLogin: allowLogin);

  Future<JavbusPage> upload(Uri uri, FormData data, {required Uri referer}) =>
      _request(uri, data: data, referer: referer);

  Future<JavbusPage> _request(
    Uri uri, {
    Uri? referer,
    Object? data,
    bool allowLogin = false,
    MovieRange? movieRange,
    CancelToken? cancelToken,
  }) async {
    if (referer != null && !isSiteUri(referer)) {
      throw const CatalogFailure('资源来源页面无效');
    }
    var target = uri;
    final epoch = _epoch;
    final owner = accountOwner;
    final readRevision = favoriteRevision;
    final jar = _cookies;
    var payload = data;
    var writeRedirected = false;
    try {
      for (var hop = 0; hop < 6; hop++) {
        if (!isSiteUri(target)) {
          throw const CatalogFailure('网站返回了不支持的页面地址');
        }
        if (epoch != _epoch) throw const CatalogFailure('账号状态已变化，请重试');
        final cookies = await jar.loadForRequest(target);
        if (epoch != _epoch) throw const CatalogFailure('账号状态已变化，请重试');
        // Override this read only; do not change the account's catalog preference.
        final range = movieRange;
        final requestCookies = [
          for (final cookie in cookies)
            if (range == null || cookie.name != 'existmag')
              '${cookie.name}=${cookie.value}',
          if (range != null)
            'existmag=${range == MovieRange.all ? 'all' : 'mag'}',
        ];
        final cancellation = cancelToken ?? CancelToken();
        _pending.add(cancellation);
        Response<String> response;
        try {
          response = await _dio
              .requestUri<String>(
                target,
                data: payload,
                cancelToken: cancellation,
                options: Options(
                  method: payload == null ? 'GET' : 'POST',
                  contentType: payload == null || payload is FormData
                      ? null
                      : Headers.formUrlEncodedContentType,
                  headers: {
                    if (referer != null) ...{
                      HttpHeaders.refererHeader: referer.toString(),
                      'X-Requested-With': 'XMLHttpRequest',
                    },
                    if (requestCookies.isNotEmpty)
                      HttpHeaders.cookieHeader: requestCookies.join('; '),
                  },
                ),
              )
              .timeout(
                const Duration(seconds: 25),
                onTimeout: () {
                  cancellation.cancel();
                  throw const CatalogNetworkFailure(
                    '网站响应超时，请重试',
                    kind: CatalogFailureKind.timeout,
                  );
                },
              );
        } finally {
          _pending.remove(cancellation);
        }
        if (epoch != _epoch) throw const CatalogFailure('账号状态已变化，请重试');
        await jar.saveFromResponse(
          target,
          (response.headers[HttpHeaders.setCookieHeader] ?? [])
              .map(Cookie.fromSetCookieValue)
              .toList(),
        );
        if (onCookiesChanged != null) await onCookiesChanged!();
        if (epoch != _epoch) throw const CatalogFailure('账号状态已变化，请重试');
        final status = response.statusCode ?? 0;
        final location = response.headers.value(HttpHeaders.locationHeader);
        if ([301, 302, 303, 307, 308].contains(status) && location != null) {
          if (payload != null && [307, 308].contains(status)) {
            throw const CatalogFailure('网站写请求发生重定向，操作结果需重新核对');
          }
          if (payload != null && [301, 302, 303].contains(status)) {
            writeRedirected = true;
          }
          if (![307, 308].contains(status)) payload = null;
          target = target.resolve(location);
          continue;
        }
        final document = html.parse(response.data ?? '');
        if (target.path.contains('/doc/driver-verify') ||
            document.querySelector('#ageVerify') != null) {
          throw const CatalogFailure(
            '网站要求完成成年确认，当前页面暂时无法读取',
            kind: CatalogFailureKind.verification,
          );
        }
        if (document.querySelector('#challenge-form, #cf-challenge-running') !=
                null ||
            (document.querySelector('title')?.text ?? '')
                .toLowerCase()
                .contains('just a moment')) {
          throw const CatalogFailure(
            '网站要求访问验证，请稍后重试',
            kind: CatalogFailureKind.verification,
          );
        }
        if (!allowLogin &&
            ((target.path == '/forum/member.php' &&
                    target.queryParameters['action'] == 'login') ||
                document.querySelector('form[id^="loginform"]') != null)) {
          if (onLoginRequired != null) await onLoginRequired!();
          throw const CatalogAccessFailure(
            '网站要求登录，请重新登录后操作',
            kind: CatalogFailureKind.login,
          );
        }
        if (status == 429) {
          throw const CatalogFailure(
            '请求过于频繁，请稍后重试',
            kind: CatalogFailureKind.rateLimited,
          );
        }
        if (status == 403) {
          throw const CatalogAccessFailure(
            '网站暂时拒绝访问，请稍后重试',
            kind: CatalogFailureKind.denied,
          );
        }
        if (status != 200 && status != 404) {
          throw CatalogFailure('网站暂时无法访问（$status），请重试');
        }
        return JavbusPage(
          target,
          status,
          document,
          source: response.data,
          owner: owner,
          favoriteRevision: readRevision,
          writeRedirected: writeRedirected,
          serverTime: _serverTime(
            response.headers.value(HttpHeaders.dateHeader),
          ),
        );
      }
      throw const CatalogFailure('网站重定向次数过多，请稍后重试');
    } on DioException catch (error) {
      if ([
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
      ].contains(error.type)) {
        throw const CatalogNetworkFailure(
          '网站响应超时，请重试',
          kind: CatalogFailureKind.timeout,
        );
      }
      if (error.type == DioExceptionType.connectionError) {
        throw const CatalogNetworkFailure(
          '网络连接失败，请检查网络后重试',
          kind: CatalogFailureKind.connection,
        );
      }
      throw const CatalogFailure(
        '网络连接失败，请检查网络后重试',
        kind: CatalogFailureKind.connection,
      );
    } on FormatException {
      throw const CatalogFailure(
        '网站响应格式异常，请稍后重试',
        kind: CatalogFailureKind.malformed,
      );
    }
  }

  Future<Uint8List> image(Uri uri, {required Uri referer}) async {
    if (!isSiteUri(uri) || !isSiteUri(referer)) {
      throw const CatalogFailure('验证码地址无效');
    }
    final epoch = _epoch;
    final jar = _cookies;
    final cookies = await jar.loadForRequest(uri);
    final token = CancelToken();
    _pending.add(token);
    try {
      final response = await _dio.getUri<List<int>>(
        uri,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {
            HttpHeaders.refererHeader: referer.toString(),
            if (cookies.isNotEmpty)
              HttpHeaders.cookieHeader: cookies
                  .map((c) => '${c.name}=${c.value}')
                  .join('; '),
          },
        ),
      );
      if (epoch != _epoch) throw const CatalogFailure('账号状态已变化，请重试');
      if (response.statusCode != 200 ||
          !(response.headers.value(HttpHeaders.contentTypeHeader) ?? '')
              .startsWith('image/') ||
          response.data == null ||
          response.data!.length > 1024 * 1024) {
        throw const CatalogFailure('验证码加载失败，请刷新');
      }
      await jar.saveFromResponse(
        uri,
        (response.headers[HttpHeaders.setCookieHeader] ?? [])
            .map(Cookie.fromSetCookieValue)
            .toList(),
      );
      return Uint8List.fromList(response.data!);
    } on DioException {
      throw const CatalogFailure('验证码加载失败，请检查网络后刷新');
    } finally {
      _pending.remove(token);
    }
  }

  /// Forum attachments may require the current site cookie. External image hosts
  /// receive only Referer, never site credentials, including across redirects.
  Future<Uint8List> media(
    Uri uri, {
    required Uri referer,
    CancelToken? cancelToken,
  }) async {
    final epoch = _epoch;
    final jar = _cookies;
    var target = uri;
    final token = cancelToken ?? CancelToken();
    _pending.add(token);
    const limit = 16 * 1024 * 1024;
    try {
      for (var hop = 0; hop < 5; hop++) {
        if (token.cancelError case final error?) throw error;
        if (!isSiteUri(referer) ||
            target.scheme != 'https' ||
            target.port != 443 ||
            target.host.isEmpty ||
            target.userInfo.isNotEmpty ||
            target.host == 'localhost') {
          throw const CatalogFailure('图片地址无效');
        }
        if (epoch != _epoch) throw const CatalogFailure('账号状态已变化');
        final site = isSiteUri(target);
        // DMM returns a successful placeholder image for unavailable originals.
        if ((target.host == 'pics.dmm.com' ||
                target.host == 'pics.dmm.co.jp') &&
            target.path.contains('/now_printing/')) {
          throw const CatalogFailure('原图暂不可用');
        }
        final cookies = site ? await jar.loadForRequest(target) : <Cookie>[];
        final response = await _dio
            .getUri<List<int>>(
              target,
              cancelToken: token,
              onReceiveProgress: (received, total) {
                if (received > limit || total > limit) {
                  token.cancel('image-size-limit');
                }
              },
              options: Options(
                responseType: ResponseType.bytes,
                headers: {
                  HttpHeaders.refererHeader: referer.toString(),
                  if (cookies.isNotEmpty)
                    HttpHeaders.cookieHeader: cookies
                        .map((c) => '${c.name}=${c.value}')
                        .join('; '),
                },
              ),
            )
            .timeout(
              const Duration(seconds: 25),
              onTimeout: () {
                token.cancel();
                throw const CatalogFailure('图片加载超时，请重试');
              },
            );
        if (epoch != _epoch) throw const CatalogFailure('账号状态已变化');
        if (site) {
          await jar.saveFromResponse(
            target,
            (response.headers[HttpHeaders.setCookieHeader] ?? [])
                .map(Cookie.fromSetCookieValue)
                .toList(),
          );
          if (onCookiesChanged != null) await onCookiesChanged!();
        }
        final location = response.headers.value(HttpHeaders.locationHeader);
        if ([301, 302, 303, 307, 308].contains(response.statusCode) &&
            location != null) {
          target = target.resolve(location);
          continue;
        }
        if (response.statusCode != 200 ||
            !(response.headers.value(HttpHeaders.contentTypeHeader) ?? '')
                .toLowerCase()
                .startsWith('image/') ||
            response.data == null ||
            response.data!.isEmpty ||
            response.data!.length > limit) {
          throw const CatalogFailure('图片无法读取，可能已失效或受访问限制');
        }
        if (epoch != _epoch) throw const CatalogFailure('账号状态已变化');
        return Uint8List.fromList(response.data!);
      }
      throw const CatalogFailure('图片重定向异常，请重试');
    } on DioException {
      throw const CatalogFailure('图片加载失败，请检查网络或访问权限后重试');
    } finally {
      _pending.remove(token);
    }
  }

  void close() => _dio.close(force: true);
}

DateTime? _serverTime(String? value) {
  if (value == null) return null;
  try {
    return HttpDate.parse(value);
  } catch (_) {
    return null;
  }
}
