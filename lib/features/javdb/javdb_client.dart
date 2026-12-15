// Protocol port: FlanChanXwO/javdb-cli (MIT), see assets/licenses/javdb-cli-LICENSE.txt.
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'javdb_models.dart';
import 'javdb_device_auth.dart';

class JavdbClient {
  JavdbClient({
    required this.deviceUuid,
    required this.deviceStore,
    Uri? host,
    Dio? dio,
    this.clock = DateTime.now,
    this.authDeviceInfo,
  }) : host = host ?? Uri.parse('https://apidd.spthgb.com'),
       _dio = dio ?? Dio() {
    JavdbSession(token: 'validation', deviceUuid: deviceUuid);
    if (this.host.scheme != 'https' ||
        !const {
          'apidd.spthgb.com',
          'apidd.czssdgz.com',
        }.contains(this.host.host) ||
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
  final JavdbDeviceStore deviceStore;
  final Future<Map<String, String>> Function()? authDeviceInfo;
  JavdbDeviceAuth? _device;
  Future<JavdbDeviceAuth>? _deviceLoading;
  Future<void> _deviceStorage = Future.value();
  int _clockOffsetSeconds = 0;
  bool _mustClearDevice = false;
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

  int get _timestamp =>
      clock().millisecondsSinceEpoch ~/ 1000 + _clockOffsetSeconds;

  Future<JavdbDeviceAuth> _ensureDevice() => _device != null
      ? Future.value(_device)
      : _deviceLoading ??= _loadDevice();

  Future<JavdbDeviceAuth> _loadDevice() async {
    try {
      await _deviceStorage;
      if (_mustClearDevice) {
        await deviceStore.clear(host.host);
        _mustClearDevice = false;
      }
      var device = await deviceStore.read(host.host);
      if (_closed) throw const JavdbFailure('JavDB 连接已关闭');
      if (device == null) {
        final body = jsonEncode({
          'platform': 'android',
          'app_version': 'official',
          'app_version_number': JavdbV2Signing.version,
        });
        final uri = host.replace(path: '/api/v2/devices');
        final cancellation = CancelToken();
        _pending.add(cancellation);
        final Map<String, dynamic> data;
        try {
          data = await _send(
            uri,
            method: 'POST',
            data: body,
            contentType: Headers.jsonContentType,
            headers: JavdbV2Signing.headers(
              method: 'POST',
              uri: uri,
              bodyHash: sha256.convert(utf8.encode(body)).toString(),
              timestamp: _timestamp,
              nonce: JavdbV2Signing.nonce(),
            ),
            cancellation: cancellation,
            bootstrap: true,
          );
        } finally {
          _pending.remove(cancellation);
        }
        try {
          final serverTime = data['server_time'];
          if (serverTime is! int) throw const FormatException();
          device = JavdbDeviceAuth(
            id: data['device_id'] as String,
            secret: data['device_secret'] as String,
            clockOffsetSeconds:
                serverTime - clock().millisecondsSinceEpoch ~/ 1000,
          );
        } on Object {
          throw const JavdbFailure(
            'JavDB 设备验证数据异常',
            kind: JavdbFailureKind.malformed,
          );
        }
        if (_closed) throw const JavdbFailure('JavDB 连接已关闭');
        await deviceStore.write(host.host, device);
      }
      if (_closed) throw const JavdbFailure('JavDB 连接已关闭');
      _clockOffsetSeconds = device.clockOffsetSeconds;
      return _device = device;
    } on JavdbFailure {
      rethrow;
    } on Object {
      throw const JavdbFailure('JavDB 设备验证未能完成，请重试');
    } finally {
      _deviceLoading = null;
    }
  }

  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, String> parameters = const {},
    bool multipart = false,
    bool anonymous = false,
    bool authIdentity = false,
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
        'app_version',
        'app_version_number',
      }.contains(key),
    )) {
      throw ArgumentError('Cannot override JavDB device identity');
    }
    if (authIdentity && (method != 'POST' || path != '/api/v1/sessions')) {
      throw ArgumentError('Device identity is only sent with login');
    }
    final values = <String, String>{
      'app_channel': 'official',
      'app_version': 'official',
      'app_version_number': JavdbV2Signing.version,
      'platform': 'android',
      ...parameters,
    };
    final ticket = _revision;
    final cancellation = CancelToken();
    _pending.add(cancellation);
    try {
      if (authIdentity) {
        final Map<String, String>? info;
        try {
          info = await authDeviceInfo?.call();
        } on Object {
          throw const JavdbFailure('设备信息未能读取，请重试');
        }
        if (info == null ||
            info.length != 3 ||
            !const {
              'device_name',
              'device_model',
              'system_version',
            }.containsAll(info.keys) ||
            info.values.any(
              (value) => value.trim().isEmpty || value.length > 512,
            )) {
          throw const JavdbFailure('设备信息未能确认，请重试');
        }
        values.addAll({'device_uuid': deviceUuid, ...info});
      }
      if (ticket != _revision || _closed) {
        throw const JavdbFailure('JavDB 会话已变化');
      }
      final device = await _ensureDevice();
      if (ticket != _revision || _closed) {
        throw const JavdbFailure('JavDB 会话已变化');
      }
      final uri = host.replace(
        path: path,
        queryParameters: method == 'POST' ? null : values,
      );
      final body = method != 'POST' ? '' : Transformer.urlEncodeMap(values);
      final result = await _send(
        uri,
        method: method,
        data: method != 'POST'
            ? null
            : multipart
            ? FormData.fromMap(values)
            : values,
        contentType: multipart ? null : Headers.formUrlEncodedContentType,
        headers: {
          ...JavdbV2Signing.headers(
            method: method,
            uri: uri,
            bodyHash: multipart
                ? 'UNSIGNED'
                : sha256.convert(utf8.encode(body)).toString(),
            timestamp: _timestamp,
            nonce: JavdbV2Signing.nonce(),
            device: device,
          ),
          if (!anonymous && _token != null) 'Authorization': 'Bearer $_token',
        },
        cancellation: cancellation,
        device: device,
      );
      if (ticket != _revision || _closed) {
        throw const JavdbFailure('JavDB 会话已变化');
      }
      return result;
    } finally {
      _pending.remove(cancellation);
    }
  }

  Future<Map<String, dynamic>> _send(
    Uri uri, {
    required String method,
    required Object? data,
    required String? contentType,
    required Map<String, String> headers,
    required CancelToken cancellation,
    bool bootstrap = false,
    JavdbDeviceAuth? device,
  }) async {
    try {
      final response = await _dio
          .requestUri<String>(
            uri,
            data: data,
            cancelToken: cancellation,
            options: Options(
              method: method,
              contentType: contentType,
              headers: {
                'User-Agent': 'Dart/3.14 (dart:io)',
                'Accept-Language': 'zh-TW',
                ...headers,
              },
            ),
          )
          .timeout(
            const Duration(seconds: 25),
            onTimeout: () {
              cancellation.cancel();
              throw const JavdbFailure(
                'JavDB 请求超时，写入结果请先核对',
                kind: JavdbFailureKind.timeout,
              );
            },
          );
      final status = response.statusCode ?? 0;
      if (status == 401 && !bootstrap) throw JavdbAuthRequired(status: status);
      if (status < 200 || status >= 300) {
        throw JavdbFailure('JavDB 请求失败（HTTP $status）', status: status);
      }
      final Map<String, dynamic> envelope;
      try {
        envelope = javdbObject(jsonDecode(response.data ?? ''));
      } on FormatException {
        throw const JavdbFailure(
          'JavDB 返回的数据格式异常',
          kind: JavdbFailureKind.malformed,
        );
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
        if (action == 'ClockSkew') {
          final time = envelope['data'] is Map
              ? envelope['data']['server_time']
              : null;
          if (time is int) {
            final offset = time - clock().millisecondsSinceEpoch ~/ 1000;
            if (offset.abs() <= 315360000) _clockOffsetSeconds = offset;
          }
        }
        if (action == 'DeviceExpired' && identical(device, _device)) {
          _device = null;
          _mustClearDevice = true;
          _deviceStorage = deviceStore.clear(host.host).then((_) {
            _mustClearDevice = false;
          }, onError: (Object _) {});
          await _deviceStorage;
        }
        if (!bootstrap &&
            const {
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
    } on DioException catch (error) {
      final timeout = const {
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
      }.contains(error.type);
      throw JavdbFailure(
        'JavDB 连接失败或已取消，写入结果请先核对',
        kind: timeout ? JavdbFailureKind.timeout : JavdbFailureKind.connection,
      );
    }
  }

  void close() {
    _closed = true;
    replaceSession(null);
    _dio.close(force: true);
  }
}
