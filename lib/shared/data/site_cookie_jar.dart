import 'package:cookie_jar/cookie_jar.dart';

/// cookie_jar 4.0.9 combines Secure/expiry with OR; enforce both conditions.
class SiteCookieJar extends DefaultCookieJar {
  SiteCookieJar([DefaultCookieJar? source]) {
    if (source == null) return;
    for (final pair in [
      (source.hostCookies, hostCookies),
      (source.domainCookies, domainCookies),
    ]) {
      for (final entry in pair.$1.entries) {
        pair.$2[entry.key] = {
          for (final path in entry.value.entries)
            path.key: {
              for (final cookie in path.value.entries)
                cookie.key: SerializableCookie.fromJson(cookie.value.toJson()),
            },
        };
      }
    }
  }
  @override
  Future<List<Cookie>> loadForRequest(Uri uri) async {
    for (final domains in [hostCookies, domainCookies]) {
      for (final paths in domains.values) {
        for (final cookies in paths.values) {
          cookies.removeWhere((_, cookie) => cookie.isExpired());
        }
      }
    }
    return (await super.loadForRequest(uri))
        .where((c) => !c.secure || uri.scheme == 'https')
        .toList();
  }
}
