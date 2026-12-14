// Protocol port: FlanChanXwO/javdb-cli (MIT), see assets/licenses/javdb-cli-LICENSE.txt.
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'javdb_models.dart';

class JavdbClient {
  JavdbClient({
    required this.deviceUuid,
    Uri? host,
    Dio? dio,
    this.clock = DateTime.now,
  }) : host = host ?? Uri.parse('https://javdb.com'),
       _dio = dio ?? Dio() {
    JavdbSession(token: 'validation', deviceUuid: deviceUuid);
    if (this.host.scheme != 'https' ||
        !const {'javdb.com', 'jdforrepam.com'}.contains(this.host.host) ||
        this.host.port != 443 ||
        this.host.userInfo.isNotEmpty ||
        !['', '/'].contains(this.host.path) ||
        this.host.hasQuery ||
        this.host.hasFragment) {
      throw ArgumentError('Untrusted JavDB API host');
    }
    _dio.options = BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: false,
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
    );
  }

  final String deviceUuid;
  final Uri host;
  final DateTime Function() clock;
  final Dio _dio;
  final _pending = <CancelToken>{};
  String? _token;
  int _revision = 0;
  bool _closed = false;
  int get revision => _revision;

  static String newDeviceUuid() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  void replaceSession(JavdbSession? session) {
    if (session != null && session.deviceUuid != deviceUuid) {
      throw ArgumentError('JavDB session belongs to another device');
    }
    _revision++;
    _token = session?.token;
    for (final token in _pending.toList()) {
      token.cancel();
    }
  }

  static String signature(int timestamp) {
    const prefix =
        '71cf27bb3c0bcdf207b64abecddc970098c7421ee7203b9cdae54478478a199e7d5'
        'a6e1a57691123c1a931c057842fb73ba3b3c83bcd69c17ccf174081e3d8aa';
    return '$timestamp.lpw6vgqzsp.${md5.convert(utf8.encode('$timestamp$prefix'))}';
  }

  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, String> parameters = const {},
    bool multipart = false,
    bool anonymous = false,
  }) async {
    if (_closed) throw const JavdbFailure('JavDB 连接已关闭');
    if (!RegExp(r'^/api/v[1-4]/[A-Za-z0-9_/-]+$').hasMatch(path) ||
        !const {'GET', 'POST', 'DELETE'}.contains(method)) {
      throw ArgumentError('Invalid JavDB request');
    }
    if (parameters.keys.any(
      (key) => const {
        'device_uuid',
        'device_model',
        'device_name',
        'platform',
        'system_version',
        'app_channel',
      }.contains(key),
    )) {
      throw ArgumentError('Cannot override JavDB device identity');
    }
    final values = <String, String>{
      'app_channel': 'official',
      'app_version': '1.9.28',
      'app_version_number': '10928',
      'platform': 'android',
      'system_version': '13',
      'device_model': 'Pixel 6',
      'device_name': 'Pixel',
      'device_uuid': deviceUuid,
      ...parameters,
    };
    final ticket = _revision;
    final cancellation = CancelToken();
    _pending.add(cancellation);
    try {
      final response = await _dio
          .requestUri<String>(
            host.replace(
              path: path,
              queryParameters: method == 'POST' ? null : values,
            ),
            data: method != 'POST'
                ? null
                : multipart
                ? FormData.fromMap(values)
                : values,
            cancelToken: cancellation,
            options: Options(
              method: method,
              headers: {
                'User-Agent': 'Dart/3.4 (dart:io)',
                'Accept-Language': 'zh-TW',
                'jdsignature': signature(
                  clock().millisecondsSinceEpoch ~/ 1000,
                ),
                if (!anonymous && _token != null)
                  'Authorization': 'Bearer $_token',
              },
              contentType: multipart ? null : Headers.formUrlEncodedContentType,
            ),
          )
          .timeout(
            const Duration(seconds: 25),
            onTimeout: () {
              cancellation.cancel();
              throw const JavdbFailure('JavDB 请求超时，写入结果请先核对');
            },
          );
      if (ticket != _revision || _closed) {
        throw const JavdbFailure('JavDB 会话已变化');
      }
      final status = response.statusCode ?? 0;
      if (status == 401) throw JavdbAuthRequired(status: status);
      if (status < 200 || status >= 300) {
        throw JavdbFailure('JavDB 请求失败（HTTP $status）', status: status);
      }
      final Map<String, dynamic> envelope;
      try {
        envelope = javdbObject(jsonDecode(response.data ?? ''));
      } on FormatException {
        throw const JavdbFailure('JavDB 返回的数据格式异常');
      }
      final success = envelope['success'];
      if (success != true &&
          success != 1 &&
          success != '1' &&
          !(success is String && success.toLowerCase() == 'true')) {
        final rawAction = envelope['action'];
        final action =
            rawAction is String &&
                RegExp(r'^[A-Za-z0-9_]{1,80}$').hasMatch(rawAction)
            ? rawAction
            : null;
        if (const {
          'JWTVerificationError',
          'Unauthorized',
          'LoginRequired',
          'TokenInvalid',
          'TokenExpired',
        }.contains(action)) {
          throw JavdbAuthRequired(action: action, status: status);
        }
        // Server messages and Dio exceptions may contain submitted credentials.
        throw JavdbFailure('JavDB 未接受本次请求', action: action, status: status);
      }
      return envelope['data'] == null
          ? <String, dynamic>{}
          : javdbObject(envelope['data']);
    } on DioException {
      throw const JavdbFailure('JavDB 连接失败或已取消，写入结果请先核对');
    } finally {
      _pending.remove(cancellation);
    }
  }

  void close() {
    _closed = true;
    replaceSession(null);
    _dio.close(force: true);
  }
}
