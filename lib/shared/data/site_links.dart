import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/forum/javbus_forum_parser.dart';
import '../../features/library/javbus_client.dart';
import '../../features/library/javbus_parser.dart';
import 'catalog.dart';

final siteLinksProvider = Provider<SiteLinks>(
  (ref) => throw StateError('SiteLinks must be initialized'),
);

/// Recognition aliases only. The transport continues to trust the main host.
class SiteLinks extends ChangeNotifier {
  SiteLinks(this.preferences, this.client) {
    reloadLocal();
  }

  void reloadLocal() {
    _domains.clear();
    try {
      final saved = preferences.getString(_key);
      if (saved != null) {
        final json = jsonDecode(saved) as Map<String, dynamic>;
        for (final entry in json.entries) {
          if (domain(entry.key) != entry.key) continue;
          final value = entry.value as Map<String, dynamic>;
          _domains[entry.key] = (
            source:
                {'manual', 'initial', 'announcement'}.contains(value['source'])
                ? value['source'] as String
                : 'announcement',
            seen: value['seen'] as int,
          );
        }
      } else {
        for (final host in const [
          'javbus.com',
          'seedmm.casa',
          'dmmsee.casa',
          'busfan.casa',
          'busjav.casa',
          'busdmm.casa',
          'buscdn.casa',
          'dmmbus.casa',
        ]) {
          _domains[host] = (source: 'initial', seen: 0);
        }
      }
    } on Object {
      // A damaged alias list cannot change the trusted request origin.
    }
    _domains['javbus.com'] = (source: 'main', seen: 0);
    notifyListeners();
  }

  static const _key = 'site.linkDomains.v1';
  final SharedPreferences preferences;
  final JavbusClient client;
  final _domains = <String, ({String source, int seen})>{};
  Map<String, ({String source, int seen})> get domains =>
      Map.unmodifiable(_domains);
  Future<void> _pending = Future.value();
  Future<int>? _refreshing;

  static String? domain(String input) {
    final text = input.trim();
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (uri == null || !_web(uri)) return null;
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    if (host.length > 253 ||
        !host.contains('.') ||
        !RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)+$').hasMatch(host) ||
        host
            .split('.')
            .any(
              (s) => s.length > 63 || s.startsWith('-') || s.endsWith('-'),
            ) ||
        !RegExp(r'[a-z]').hasMatch(host.split('.').last)) {
      return null;
    }
    return host;
  }

  static bool _web(Uri uri) =>
      {'http', 'https'}.contains(uri.scheme) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.port == (uri.scheme == 'https' ? 443 : 80);

  bool recognizes(Uri uri) =>
      _web(uri) && _domains.containsKey(domain(uri.toString()));

  Future<void> _change(
    void Function(Map<String, ({String source, int seen})>) edit,
  ) {
    final operation = _pending.then((_) async {
      final next = Map.of(_domains);
      edit(next);
      if (!await preferences.setString(
        _key,
        jsonEncode({
          for (final e in next.entries)
            e.key: {'source': e.value.source, 'seen': e.value.seen},
        }),
      )) {
        throw StateError('Cannot save link domains');
      }
      _domains
        ..clear()
        ..addAll(next);
      notifyListeners();
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> add(String input) {
    final host = domain(input);
    if (host == null) throw const FormatException('请输入有效的域名或 http/https 地址');
    return _change((next) {
      if (host != 'javbus.com') {
        next[host] = (
          source: 'manual',
          seen: DateTime.now().millisecondsSinceEpoch,
        );
      }
    });
  }

  Future<void> remove(String host) => _change((next) {
    if (host != 'javbus.com') next.remove(host);
  });

  Future<int> observe(JavbusPage page) async {
    if (page.status != 200 ||
        !JavbusClient.isSiteUri(page.uri) ||
        page.uri.path != '/' ||
        page.uri.hasQuery ||
        page.document.querySelector('#ageVerify, form[id^="loginform"]') !=
            null) {
      return 0;
    }
    final found = <String>{};
    for (final row in page.document.querySelectorAll(
      '.alert-common .row > div',
    )) {
      final label = row.querySelector('strong')?.text ?? '';
      if (!RegExp(r'永久域名|防屏蔽地址').hasMatch(label)) continue;
      final anchor = row.querySelector('a[href]');
      final href = anchor?.attributes['href'];
      final uri = href == null ? null : Uri.tryParse(href);
      if (uri == null ||
          uri.scheme != 'https' ||
          (uri.path.isNotEmpty && uri.path != '/') ||
          uri.hasQuery ||
          uri.hasFragment) {
        continue;
      }
      final host = domain(href!);
      if (host != null && domain(anchor!.text.trim()) == host) found.add(host);
    }
    if (found.isEmpty) return 0;
    await _change((next) {
      for (final host in found) {
        if (host != 'javbus.com') {
          next[host] = (
            source: next[host]?.source == 'manual' ? 'manual' : 'announcement',
            seen: DateTime.now().millisecondsSinceEpoch,
          );
        }
      }
    });
    return found.length;
  }

  /// Unknown clicks and the settings action share one in-flight homepage read.
  Future<int> refresh() {
    final current = _refreshing;
    if (current != null) return current;
    late final Future<int> request;
    request =
        (() async {
          final page = await client.get(Uri.parse('$javbusOrigin/'));
          if (await observe(page) == 0) {
            throw StateError('Homepage announcement unavailable');
          }
          return _domains.length;
        })().whenComplete(() {
          if (identical(_refreshing, request)) _refreshing = null;
        });
    return _refreshing = request;
  }

  String? route(Uri uri) => recognizes(uri) ? candidateRoute(uri) : null;

  /// Only read-only destinations already implemented by the app are accepted.
  static String? candidateRoute(Uri original) {
    try {
      return _candidateRoute(original);
    } on FormatException {
      return null;
    } on CatalogFailure {
      return null;
    }
  }

  static String? _candidateRoute(Uri original) {
    if (!_web(original)) return null;
    final uri = original.replace(
      scheme: 'https',
      host: 'www.javbus.com',
      port: 443,
    );
    final q = uri.queryParameters;
    if (uri.queryParametersAll.values.any((v) => v.length != 1)) return null;
    bool numeric(String? v) => v != null && RegExp(r'^[1-9]\d*$').hasMatch(v);
    final thread = JavbusForumParser.postId(uri);
    if (thread != null) {
      if (q.keys.any(
            (k) => !{
              'mod',
              'tid',
              'page',
              'extra',
              'ordertype',
              'authorid',
              'highlight',
              'pid',
            }.contains(k),
          ) ||
          (q['page'] != null && !numeric(q['page'])) ||
          (q['authorid'] != null && !numeric(q['authorid']))) {
        return null;
      }
      final page = JavbusForumParser.canonicalThreadUri(uri)
          .queryParameters['page']!;
      final fragmentPid = RegExp(r'^(?:pid|post_)([1-9]\d*)$')
          .firstMatch(uri.fragment)
          ?.group(1);
      final pid = numeric(q['pid']) ? q['pid'] : fragmentPid;
      return Uri(
        path: '/post/$thread',
        queryParameters: {
          'page': page,
          if (q['authorid'] != null) 'author': q['authorid']!,
          'reply': ?pid,
        },
      ).toString();
    }
    if (uri.path == '/forum/forum.php' &&
        q['mod'] == 'redirect' &&
        q['goto'] == 'findpost' &&
        numeric(q['ptid']) &&
        numeric(q['pid']) &&
        q.keys.every({'mod', 'goto', 'ptid', 'pid'}.contains)) {
      return '/post/javbus:post:${q['ptid']}?reply=${q['pid']}';
    }
    if (uri.path == '/forum/home.php' &&
        q['mod'] == 'space' &&
        numeric(q['uid']) &&
        q.keys.every({'mod', 'uid'}.contains)) {
      return '/space/javbus:user:${q['uid']}';
    }
    if (uri.hasQuery) return null;
    final actress = JavbusParser.actressId(uri);
    if (actress != null) return '/item/$actress';
    final genre = JavbusParser.genreId(uri);
    if (genre != null) return '/genre/$genre';
    final vendor = JavbusParser.vendorId(uri);
    if (vendor != null) return '/vendor/$vendor';
    final movie = JavbusParser.movieId(uri);
    // Directory and account routes are not movie codes.
    if (movie != null && RegExp(r'\d').hasMatch(uri.path)) {
      return '/item/$movie';
    }
    return null;
  }
}
