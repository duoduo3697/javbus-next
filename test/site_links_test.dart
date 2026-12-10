import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/shared/data/site_links.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_repository.dart';

import 'support.dart';
import 'javbus_test.dart' show client, body, page, fixture, FixtureAdapter;

String announcement(List<String> hosts) =>
    '''
<div class="alert alert-info alert-common"><div class="row">
<div><strong>永久域名：</strong><a href="https://www.javbus.com">https://www.javbus.com</a></div>
${hosts.map((h) => '<div><strong>防屏蔽地址：</strong><a href="https://$h">https://$h</a></div>').join()}
</div></div>''';

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'entry.zipActivated.v1': true});
    prefs = await SharedPreferences.getInstance();
  });

  test('aliases normalize only bare/www hosts and persist independently of browsing cache', () async {
    final links = SiteLinks(prefs, JavbusClient());
    expect(
      links.route(Uri.parse('http://seedmm.casa/ABP-001')),
      '/item/javbus:movie:ABP-001',
    );
    expect(
      links.route(Uri.parse('https://www.javbus.com.evil.test/ABP-001')),
      isNull,
    );
    expect(links.route(Uri.parse('https://other.seedmm.casa/ABP-001')), isNull);
    await links.add('https://www.alias.example.test/star/fixture');
    await links.remove('busfan.casa');
    await links.remove('javbus.com');
    final restored = SiteLinks(prefs, JavbusClient());
    expect(
      restored.route(Uri.parse('https://alias.example.test/star/fixture')),
      '/item/javbus:actress:fixture',
    );
    expect(restored.domains['alias.example.test']?.source, 'manual');
    expect(restored.domains.containsKey('busfan.casa'), isFalse);
    expect(restored.domains.containsKey('javbus.com'), isTrue);
    expect(prefs.getBool('entry.zipActivated.v1'), isTrue);
  });

  test('rotating announcements merge; untrusted pages and unrelated links cannot add aliases', () async {
    final links = SiteLinks(prefs, JavbusClient());
    await links.observe(page(announcement(['first.example.test'])));
    await links.observe(page(announcement(['second.example.test'])));
    expect(
      links.domains.keys,
      containsAll(['first.example.test', 'second.example.test']),
    );
    expect(links.domains['second.example.test']?.source, 'announcement');
    await links.observe(
      page(announcement(['ignored.example.test']), path: '/ABP-001'),
    );
    await links.observe(
      JavbusPage(
        Uri.parse('https://alias.example.test/'),
        200,
        page(announcement(['ignored.example.test'])).document,
      ),
    );
    await links.observe(
      page(
        '<div id="ageVerify"></div>${announcement(['ignored.example.test'])}',
      ),
    );
    await links.observe(
      page('''<div class="alert-common"><div class="row">
      <div><strong>广告：</strong><a href="https://ignored.example.test">https://ignored.example.test</a></div>
      <div><strong>防屏蔽地址：</strong><a href="https://ignored.example.test">https://different.example.test</a></div>
      </div></div>'''),
    );
    expect(links.domains.containsKey('ignored.example.test'), isFalse);
  });

  test(
    'movie homepage response updates aliases without an additional request',
    () async {
      final adapter = FixtureAdapter(
        (_) => body('${announcement(['new.example.test'])}${fixture('list')}'),
      );
      final transport = client(adapter);
      final links = SiteLinks(prefs, transport);
      final repository = JavbusCatalogRepository(
        MemoryStore(),
        client: transport,
        observePage: links.observe,
      );
      expect(adapter.calls, isEmpty);
      await repository.fetch(const FeedQuery(ContentKind.movie), 0);
      expect(adapter.calls.length, 1);
      expect(adapter.calls.single.uri.toString(), 'https://www.javbus.com/');
      expect(links.domains.containsKey('new.example.test'), isTrue);
      transport.close();
    },
  );

  test('concurrent explicit refreshes share one main-domain GET', () async {
    final adapter = FixtureAdapter(
      (_) => body(announcement(['refresh.example.test'])),
    );
    final transport = client(adapter);
    final links = SiteLinks(prefs, transport);
    await Future.wait([links.refresh(), links.refresh(), links.refresh()]);
    expect(adapter.calls.length, 1);
    expect(adapter.calls.single.uri.host, 'www.javbus.com');
    expect(
      links.route(Uri.parse('https://refresh.example.test/ABP-001')),
      isNotNull,
    );
    await expectLater(
      transport.get(Uri.parse('https://refresh.example.test/')),
      throwsA(isA<CatalogFailure>()),
    );
    expect(adapter.calls.length, 1);
    transport.close();
  });

  test('routes cover catalog details, taxonomy and user space', () {
    final links = SiteLinks(prefs, JavbusClient());
    final cases = {
      '/ABP-001': '/item/javbus:movie:ABP-001',
      '/star/fixture': '/item/javbus:actress:fixture',
      '/genre/fixture': '/genre/javbus:genre:fixture',
      '/studio/fixture': '/vendor/javbus:studio:fixture',
      '/label/fixture': '/vendor/javbus:label:fixture',
      '/series/fixture': '/vendor/javbus:series:fixture',
      '/forum/home.php?mod=space&uid=123': '/space/javbus:user:123',
    };
    for (final e in cases.entries) {
      expect(
        links.route(Uri.parse('https://www.seedmm.casa${e.key}')),
        e.value,
      );
    }
  });

  test(
    'post routes preserve page, author filter and target floor across aliases',
    () {
      final links = SiteLinks(prefs, JavbusClient());
      var route = Uri.parse(
        links.route(
          Uri.parse('https://seedmm.casa/forum/thread-123-5-1.html#pid456'),
        )!,
      );
      expect(route.path, '/post/javbus:post:123');
      expect(route.queryParameters, {'page': '5', 'reply': '456'});
      route = Uri.parse(
        links.route(
          Uri.parse(
            'https://seedmm.casa/forum/forum.php?mod=viewthread&tid=123&page=3&authorid=42#post_456',
          ),
        )!,
      );
      expect(route.queryParameters, {
        'page': '3',
        'author': '42',
        'reply': '456',
      });
      expect(
        links.route(
          Uri.parse(
            'https://seedmm.casa/forum/forum.php?mod=redirect&goto=findpost&ptid=123&pid=456',
          ),
        ),
        '/post/javbus:post:123?reply=456',
      );
    },
  );

  test('actions, unsupported paths, duplicate parameters and deceptive URLs are not internal routes', () {
    for (final raw in [
      'javascript:alert(1)',
      'https://user:password@seedmm.casa/ABP-001',
      'https://seedmm.casa:8443/ABP-001',
      'https://seedmm.casa/actresses',
      'https://seedmm.casa/forum/member.php?mod=logging&action=logout',
      'https://seedmm.casa/forum/forum.php?mod=post&action=reply&tid=123',
      'https://seedmm.casa/forum/forum.php?mod=viewthread&tid=123&action=delete',
      'https://seedmm.casa/forum/forum.php?mod=viewthread&tid=123&tid=456',
      'https://seedmm.casa/forum/forum.php?mod=viewthread&tid=123&page=0',
      'https://seedmm.casa/forum/thread-123-0-1.html',
      'https://seedmm.casa/forum/forum.php?mod=viewthread&tid=123&highlight=%FF',
      'https://seedmm.casa/ABP-001?logout=1',
    ]) {
      expect(SiteLinks.candidateRoute(Uri.parse(raw)), isNull, reason: raw);
    }
    for (final raw in [
      '127.0.0.1',
      'localhost',
      'https://user@alias.example.test',
      'ftp://alias.example.test',
      '-bad.example.test',
    ]) {
      expect(SiteLinks.domain(raw), isNull, reason: raw);
    }
  });
}
