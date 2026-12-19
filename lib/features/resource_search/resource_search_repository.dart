import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import 'resource_search_models.dart';
import 'resource_search_parser.dart';

final resourceSearchRepositoryProvider = Provider<ResourceSearchRepository>((
  ref,
) {
  final repository = ResourceSearchRepository();
  ref.onDispose(repository.close);
  return repository;
});

/// Public, isolated transport: no account client, cookies, tokens, or disk cache.
class ResourceSearchRepository {
  ResourceSearchRepository({Dio? dio}) : _dio = dio ?? Dio() {
    _dio.options = BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: false,
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
      headers: {'User-Agent': 'Mozilla/5.0', 'Accept': 'text/html'},
    );
  }
  final Dio _dio;

  void close() => _dio.close(force: true);

  Future<String> read(
    ResourceSite site,
    Uri uri,
    CancelToken cancel, {
    Uri? referer,
  }) async {
    if (!site.accepts(uri)) throw const CatalogFailure('资源地址无效');
    try {
      final response = await _dio.getUri<String>(
        uri,
        cancelToken: cancel,
        options: Options(
          headers: referer != null && site.accepts(referer)
              ? {'Referer': referer.toString()}
              : null,
        ),
      );
      if (response.statusCode == 429) {
        throw const CatalogFailure(
          '来源请求过于频繁，请稍后重试',
          kind: CatalogFailureKind.rateLimited,
        );
      }
      if (response.statusCode == 403) {
        throw const CatalogFailure(
          '来源拒绝访问或需要验证',
          kind: CatalogFailureKind.denied,
        );
      }
      if (response.statusCode != 200 ||
          response.data == null ||
          response.data!.length > 2 * 1024 * 1024 ||
          !(response.headers.value('content-type') ?? '')
              .toLowerCase()
              .contains('text/html')) {
        throw const CatalogFailure(
          '来源返回了异常页面',
          kind: CatalogFailureKind.malformed,
        );
      }
      return response.data!;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      throw CatalogFailure(
        '无法连接资源来源，请重试',
        kind:
            error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.receiveTimeout
            ? CatalogFailureKind.timeout
            : CatalogFailureKind.connection,
      );
    }
  }

  Future<Uri> searchUri(
    ResourceSite site,
    String query,
    CancelToken cancel, {
    bool broad = false,
  }) async {
    if (query.isEmpty || query.length > 200) {
      throw const CatalogFailure('搜索词长度不合适');
    }
    return switch (site) {
      ResourceSite.magnet => Uri.https(site.host, '/search', {
        'q': query,
        'sort': 'relevance',
      }),
      ResourceSite.kitty => Uri.https(site.host, '/search', {
        'key': query,
        'match': broad ? '' : 'and',
      }),
      ResourceSite.sukebei => Uri.https(site.host, '/', {
        'q': query,
        'f': '0',
        'c': '2_2',
      }),
      ResourceSite.u9 => Uri.https(site.host, '/', {
        'type': '2',
        'search': query,
      }),
      ResourceSite.u3 => Uri.https(site.host, '/', {
        'search2': ResourceSearchParser.u3Token(
          await read(site, site.origin, cancel),
        ),
        'search': query,
      }),
    };
  }

  Future<ResourceSearchPage> search(
    ResourceSite site,
    Uri uri,
    CancelToken cancel,
  ) async => ResourceSearchParser.parse(
    site,
    uri,
    await read(site, uri, cancel, referer: site.origin),
  );

  Future<String> resolve(
    ResourceCandidate item,
    Uri referer,
    CancelToken cancel,
  ) async =>
      item.magnet ??
      ResourceSearchParser.detailMagnet(
        item,
        await read(item.site, item.detail, cancel, referer: referer),
      );
}
