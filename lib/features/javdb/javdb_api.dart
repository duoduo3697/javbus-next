// Protocol port: FlanChanXwO/javdb-cli (MIT), see assets/licenses/javdb-cli-LICENSE.txt.
import 'dart:convert';

import 'javdb_client.dart';
import 'javdb_models.dart';

/// Explicit, single-page operations; JSON fields remain available to adapters.
class JavdbApi {
  JavdbApi(this.client);
  final JavdbClient client;
  JavdbCaptcha? _challenge;
  int _captchaRevision = 0;

  Future<Map<String, dynamic>> startup() => client.request('/api/v1/startup');
  Future<Map<String, dynamic>> user() => client.request('/api/v1/users');

  Future<JavdbCaptcha> loginCaptcha() async {
    _challenge = null;
    final captchaRevision = ++_captchaRevision;
    final revision = client.revision;
    final data = await client.request(
      '/api/v1/auth/captcha',
      method: 'POST',
      anonymous: true,
    );
    if (captchaRevision != _captchaRevision) {
      throw const JavdbFailure('JavDB 验证码已更新');
    }
    try {
      final key = data['captcha_key'] as String;
      final seconds = data['expires_in'] as int;
      final image = base64Decode(data['image'] as String);
      if (data['captcha_type'] != 'image' ||
          key.isEmpty ||
          seconds <= 0 ||
          image.length < 6 ||
          !const [
            'GIF87a',
            'GIF89a',
          ].contains(ascii.decode(image.sublist(0, 6)))) {
        throw const FormatException();
      }
      return _challenge = JavdbCaptcha(
        key: key,
        image: image,
        expiresAt: client.clock().add(Duration(seconds: seconds)),
        host: client.host,
        deviceUuid: client.deviceUuid,
        revision: revision,
      );
    } on Object {
      throw const JavdbFailure('JavDB 验证码数据异常，请刷新');
    }
  }

  Future<JavdbSession> login({
    required String username,
    required String password,
    required JavdbCaptcha challenge,
    required String answer,
  }) async {
    if (!identical(challenge, _challenge) ||
        challenge.revision != client.revision ||
        challenge.host != client.host ||
        challenge.deviceUuid != client.deviceUuid ||
        !client.clock().isBefore(challenge.expiresAt)) {
      throw const JavdbFailure('JavDB 验证码已失效，请刷新');
    }
    if (username.trim().isEmpty || password.isEmpty || answer.trim().isEmpty) {
      throw ArgumentError('Login fields must not be empty');
    }
    // A challenge is consumed even if the request result is unknown.
    _challenge = null;
    final captchaRevision = _captchaRevision;
    final data = await client.request(
      '/api/v1/sessions',
      method: 'POST',
      authIdentity: true,
      multipart: true,
      anonymous: true,
      parameters: {
        'username': username.trim(),
        'password': password,
        'captcha_key': challenge.key,
        'captcha': answer.trim(),
      },
    );
    if (captchaRevision != _captchaRevision) {
      throw const JavdbFailure('JavDB 登录过程已变化，请重新登录');
    }
    final token = data['token'] ?? data['access_token'];
    if (token is! String || token.isEmpty) {
      throw const JavdbFailure('JavDB 未返回有效的登录会话');
    }
    final session = JavdbSession(token: token, deviceUuid: client.deviceUuid);
    client.replaceSession(session);
    return session;
  }

  Future<Map<String, dynamic>> search(
    String keyword, {
    JavdbZone? zone = JavdbZone.fc2,
    String type = 'movie',
    int page = 1,
    int limit = 20,
    String? sort,
    String? filter,
  }) {
    if (keyword.trim().isEmpty ||
        !const {
          'movie',
          'actor',
          'maker',
          'director',
          'series',
          'code',
          'list',
        }.contains(type)) {
      throw ArgumentError('Invalid JavDB search');
    }
    return client.request(
      '/api/v2/search',
      parameters: {
        'q': type == 'movie' ? normalizeJavdbNumber(keyword) : keyword.trim(),
        'type': type,
        ..._paging(page, limit),
        if (zone != null) 'movie_type': '${zone.index}',
        'movie_sort_by': ?sort,
        'movie_filter_by': ?filter,
      },
    );
  }

  Future<String> resolveMovie(
    String number, {
    JavdbZone? zone = JavdbZone.fc2,
  }) async {
    final normalized = normalizeJavdbNumber(
      zone == JavdbZone.fc2 && RegExp(r'^\d+$').hasMatch(number.trim())
          ? 'FC2-${number.trim()}'
          : number,
    ).toUpperCase();
    final data = await search(normalized, zone: zone);
    final ids = <String>{};
    for (final movie in javdbItems(data, 'movies')) {
      if (normalizeJavdbNumber('${movie['number']}').toUpperCase() ==
          normalized) {
        ids.add(javdbResourceId(movie['id'] as String));
      }
    }
    if (ids.length != 1) {
      throw const JavdbFailure('未找到唯一精确匹配的 JavDB 影片');
    }
    return ids.single;
  }

  Future<List<Map<String, dynamic>>> tags({
    JavdbZone zone = JavdbZone.fc2,
  }) async => javdbItems(
    await client.request('/api/v2/tags', parameters: {'type': '${zone.index}'}),
    'tags',
  );

  Future<Map<String, dynamic>> browse({
    JavdbZone zone = JavdbZone.fc2,
    List<String> flags = const [],
    List<String> tags = const [],
    int? year,
    int? month,
    String sort = 'release',
    bool ascending = false,
    int page = 1,
    int limit = 20,
  }) {
    _flags(flags);
    if ((year != null && (year < 1900 || year > 9999)) ||
        (month != null && (month < 1 || month > 12))) {
      throw ArgumentError('Invalid JavDB date filter');
    }
    for (final tag in tags) {
      javdbResourceId(tag);
    }
    return client.request(
      '/api/v1/movies/tags',
      parameters: {
        'filter_by':
            '${zone.index}:t:${flags.join(',')}:${tags.join(',')}:${year ?? ''}::${month ?? ''}',
        'sort_by': _sort(sort),
        'order_by': ascending ? 'asc' : 'desc',
        ..._paging(page, limit),
      },
    );
  }

  Future<Map<String, dynamic>> entityMovies(
    JavdbEntity entity,
    String id, {
    JavdbZone zone = JavdbZone.fc2,
    List<String> flags = const [],
    List<String> tags = const [],
    String sort = 'release',
    bool ascending = false,
    int page = 1,
    int limit = 20,
  }) {
    _flags(flags);
    for (final tag in tags) {
      javdbResourceId(tag);
    }
    final letter = switch (entity) {
      JavdbEntity.actor => 'a',
      JavdbEntity.series => 's',
      JavdbEntity.maker => 'm',
      JavdbEntity.director => 'd',
      JavdbEntity.code => 'c',
    };
    return client.request(
      '/api/v1/movies/tags',
      parameters: {
        'filter_by':
            '${zone.index}:$letter:${javdbResourceId(id)}${flags.isEmpty ? '' : ':${flags.join(',')}::'}',
        'filter_by_tags': tags.join(','),
        'sort_by': _sort(sort),
        'order_by': ascending ? 'asc' : 'desc',
        ..._paging(page, limit),
      },
    );
  }

  Future<Map<String, dynamic>> entity(JavdbEntity kind, String id) =>
      client.request('/api/v1/${_entityPath(kind)}/${javdbResourceId(id)}');

  Future<Map<String, dynamic>> movie(String id) async => javdbObject(
    (await client.request('/api/v4/movies/${javdbResourceId(id)}'))['movie'],
  );

  Future<List<Map<String, dynamic>>> magnets(String id) async {
    final rows = javdbItems(
      await client.request('/api/v1/movies/${javdbResourceId(id)}/magnets'),
      'magnets',
    );
    for (final row in rows) {
      javdbMagnet(row);
    }
    return rows;
  }

  Future<List<Map<String, dynamic>>> comments(
    String id, {
    int page = 1,
    int limit = 20,
  }) async => javdbItems(
    await client.request(
      '/api/v1/movies/${javdbResourceId(id)}/reviews',
      parameters: _paging(page, limit),
    ),
    'reviews',
  );

  Future<Map<String, dynamic>> movieRankings({
    JavdbZone zone = JavdbZone.fc2,
    JavdbPeriod period = JavdbPeriod.weekly,
  }) => client.request(
    '/api/v1/rankings',
    parameters: {'type': '${zone.index}', 'period': period.name},
  );

  /// The official actor ranking is monthly; `type` is a numeric video zone.
  /// Only the verified censored scope is exposed by this client.
  Future<Map<String, dynamic>> actorRankings() =>
      client.request('/api/v1/rankings/actors', parameters: {'type': '0'});

  Future<Map<String, dynamic>> actorRecommendations() =>
      client.request('/api/v1/actors/recommend');

  Future<Map<String, dynamic>> weeklyRecommendations({int period = -1}) {
    if (period != -1 && period < 1) throw ArgumentError('Invalid issue');
    return client.request(
      '/api/v1/movies/recommend',
      parameters: {'period': '$period'},
    );
  }

  Future<Map<String, dynamic>> recommendationPeriods({
    int page = 1,
    int limit = 20,
  }) => client.request(
    '/api/v1/movies/recommend_periods',
    parameters: _paging(page, limit),
  );

  Future<Map<String, dynamic>> playbackRankings({
    JavdbZone zone = JavdbZone.fc2,
    JavdbPeriod period = JavdbPeriod.weekly,
  }) => client.request(
    '/api/v1/rankings/playback',
    parameters: {'filter_by': '${zone.index}', 'period': period.name},
  );

  Future<Map<String, dynamic>> top250({
    JavdbZone? zone = JavdbZone.fc2,
    int? year,
    int startRank = 1,
    int page = 1,
    int limit = 20,
    bool ignoreWatched = false,
  }) {
    if (startRank < 1 || (year != null && (year < 1900 || year > 9999))) {
      throw ArgumentError('Invalid JavDB ranking range');
    }
    return client.request(
      '/api/v1/movies/top',
      parameters: {
        'type': year != null
            ? 'year'
            : zone != null
            ? 'video_type'
            : 'all',
        'type_value': '${year ?? zone?.index ?? 'all'}',
        'start_rank': '$startRank',
        'ignore_watched': '$ignoreWatched',
        ..._paging(page, limit),
      },
    );
  }

  Future<List<Map<String, dynamic>>> collected(
    JavdbEntity kind, {
    int page = 1,
  }) async {
    final key = _entityPath(kind);
    return javdbItems(
      await client.request(
        '/api/v1/users/collected_$key',
        parameters: _paging(page),
      ),
      key,
    );
  }

  Future<Map<String, dynamic>> collectActor(String id, bool selected) =>
      client.request(
        '/api/v1/actors/${javdbResourceId(id)}/collect_actions',
        method: 'POST',
        multipart: true,
        parameters: {'name': selected ? 'collect' : 'uncollect'},
      );

  Future<List<Map<String, dynamic>>> reviewMovies(
    JavdbWatchStatus status, {
    int page = 1,
  }) async => javdbItems(
    await client.request(
      '/api/v2/users/review_movies',
      parameters: {'status': _status(status), ..._paging(page)},
    ),
    'movies',
  );

  Future<List<Map<String, dynamic>>> recentViewed() async =>
      javdbItems(await client.request('/api/v1/users/recent_viewed'), 'movies');

  Future<Map<String, dynamic>> markMovie(
    String id,
    JavdbWatchStatus status, {
    int score = 0,
    String content = '',
  }) {
    if (score < 0 || score > 5) throw ArgumentError('Invalid JavDB score');
    return client.request(
      '/api/v1/movies/${javdbResourceId(id)}/reviews',
      method: 'POST',
      parameters: {
        'status': _status(status),
        'score': '$score',
        'content': content,
      },
    );
  }

  Future<void> deleteReview(String movieId, String reviewId) async {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(reviewId)) {
      throw ArgumentError('Invalid JavDB review ID');
    }
    await client.request(
      '/api/v1/movies/${javdbResourceId(movieId)}/reviews/$reviewId',
      method: 'DELETE',
    );
  }

  Future<Map<String, dynamic>> myLists({
    int page = 1,
    int limit = 20,
    String sort = 'created',
  }) => client.request(
    '/api/v1/lists',
    parameters: {..._paging(page, limit), 'sort_by': sort},
  );

  Future<Map<String, dynamic>> list(String id) =>
      client.request('/api/v1/lists/${javdbResourceId(id)}');

  Future<Map<String, dynamic>> relatedLists(
    String movieId, {
    int page = 1,
    int limit = 20,
  }) => client.request(
    '/api/v1/lists/related',
    parameters: {'movie_id': javdbResourceId(movieId), ..._paging(page, limit)},
  );

  Future<List<Map<String, dynamic>>> simpleLists(String movieId) async =>
      javdbItems(
        await client.request(
          '/api/v1/lists/simple',
          parameters: {'movie_id': javdbResourceId(movieId)},
        ),
        'lists',
      );

  Future<void> addToList(String listId, String movieId) =>
      _listAction(listId, movieId, 'add');
  Future<void> removeFromList(String listId, String movieId) =>
      _listAction(listId, movieId, 'remove');

  Future<void> _listAction(String listId, String movieId, String action) async {
    await client.request(
      '/api/v1/lists/${javdbResourceId(listId)}/movie_actions',
      method: 'POST',
      parameters: {'movie_id': javdbResourceId(movieId), 'name': action},
    );
  }

  static Map<String, String> _paging(int page, [int? limit]) {
    if (page < 1 || (limit != null && limit < 1)) {
      throw ArgumentError('Invalid JavDB page');
    }
    return {'page': '$page', if (limit != null) 'limit': '$limit'};
  }

  static String _entityPath(JavdbEntity kind) => switch (kind) {
    JavdbEntity.actor => 'actors',
    JavdbEntity.series => 'series',
    JavdbEntity.maker => 'makers',
    JavdbEntity.director => 'directors',
    JavdbEntity.code => 'codes',
  };
  static String _status(JavdbWatchStatus status) =>
      status == JavdbWatchStatus.watched ? 'watched' : 'want_watch';
  static void _flags(List<String> flags) {
    if (flags.any(
      (flag) => !const {'p', 'k', 'm', 'l', 'c', 's', 'i', 'v'}.contains(flag),
    )) {
      throw ArgumentError('Invalid JavDB filter flag');
    }
  }

  static String _sort(String sort) {
    if (!const {
      'hit',
      'release',
      'score',
      'update',
      'want_watch_count',
      'watched_count',
    }.contains(sort)) {
      throw ArgumentError('Invalid JavDB sort');
    }
    return sort;
  }
}
