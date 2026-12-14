// Image protocol port: FlanChanXwO/javdb-cli (MIT).
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'javdb_models.dart';

Uint8List decodeJavdbImage(Uint8List bytes) {
  bool recognized(Uint8List b) {
    bool starts(List<int> head) =>
        b.length >= head.length &&
        List.generate(head.length, (i) => b[i] == head[i]).every((v) => v);
    return starts([0xff, 0xd8, 0xff]) ||
        starts([137, 80, 78, 71, 13, 10, 26, 10]) ||
        starts([71, 73, 70, 56, 55, 97]) ||
        starts([71, 73, 70, 56, 57, 97]) ||
        (b.length >= 12 &&
            ((String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
                    String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') ||
                (String.fromCharCodes(b.sublist(4, 8)) == 'ftyp' &&
                    const {
                      'avif',
                      'avis',
                      'heic',
                      'heix',
                      'mif1',
                    }.contains(String.fromCharCodes(b.sublist(8, 12))))));
  }

  if (recognized(bytes)) return bytes;
  if (bytes.length >= 2) {
    final decoded = Uint8List.fromList([
      for (final byte in bytes.skip(1)) byte ^ bytes.first,
    ]);
    if (recognized(decoded)) return decoded;
  }
  throw const JavdbFailure('JavDB 图片格式异常');
}

/// Separate transport prevents account credentials being forwarded to image CDNs.
class JavdbImages {
  JavdbImages({Dio? dio}) : _dio = dio ?? Dio() {
    _dio.options = BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: false,
      validateStatus: (_) => true,
      responseType: ResponseType.bytes,
      headers: {
        'User-Agent': 'Dart/3.4 (dart:io)',
        'Referer': 'https://javdb.com/',
      },
    );
  }
  final Dio _dio;
  Future<Uint8List> fetch(Uri uri, {CancelToken? cancelToken}) async {
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        !const {'tp.mllsh.com', 'c0.jdbstatic.com'}.contains(uri.host)) {
      throw const JavdbFailure('JavDB 图片地址不受信任');
    }
    try {
      final response = await _dio.getUri<List<int>>(
        uri,
        cancelToken: cancelToken,
      );
      final status = response.statusCode ?? 0;
      if (status != 200 ||
          response.data == null ||
          response.data!.length > 16 * 1024 * 1024) {
        throw JavdbFailure('JavDB 图片读取失败', status: status);
      }
      return decodeJavdbImage(Uint8List.fromList(response.data!));
    } on DioException {
      throw const JavdbFailure('JavDB 图片连接失败');
    }
  }

  void close() => _dio.close(force: true);
}
