import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/site_favorites.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/maker_follows.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'auth_test.dart' show FakeSite, MemorySession, authenticated, moviePage;
import 'javbus_test.dart' show body, page;
import 'support.dart';

const maker = CatalogVendor(id: 'javbus:studio:demo', name: '虚构制作商');

class MakerSite extends FakeSite {
  bool makerSelected = false, badPage = false, badPager = false;
  int makerWrites = 0;
  @override
  ResponseBody respond(RequestOptions r) {
    if (r.uri.path == '/' && signed(r)) {
      return body(
        '<a href="/member/&mdl=favor&sort=2">发行商</a><a href="/member/&mdl=favor&sort=1">制作商</a><a href="/member.php?mdl=logout">退出</a>',
      );
    }
    if (r.uri.path == '/DEMO-001') {
      return body(
        moviePage().replaceFirst(
          'value="studio-opaque" title="收藏"',
          'value="studio-opaque" title="${makerSelected ? '取消收藏' : '收藏'}"',
        ),
      );
    }
    if (r.uri.path == '/ajax/addfavorite.php' &&
        r.uri.queryParameters['code'] == 'studio-opaque') {
      makerWrites++;
      if (!failBeforeWrite) makerSelected = !makerSelected;
      return body(
        'unavailable',
        status: 503,
      ); // Ambiguous response must only read back.
    }
    if (r.uri.path.startsWith('/member/') && r.uri.path.contains('sort=2')) {
      return body('<h4>您目前沒有任何收藏</h4>');
    }
    if (r.uri.path.startsWith('/member/')) {
      if (badPage) return body('<h1>Unknown response</h1>');
      if (!makerSelected) return body('<h4>您目前沒有任何收藏</h4>');
      return body(
        '<div id="waterfall"><a class="avatar-box" href="/studio/demo"><div class="photo-info"><span>虚构制作商<button disabled>有碼</button></span></div></a></div>${badPager ? '<a id="next" href="/member/&mdl=favor&sort=2&page=2">下一页</a>' : ''}',
      );
    }
    return super.respond(r);
  }
}

CatalogItem work(String code) => CatalogItem(
  id: 'javbus:movie:$code',
  kind: ContentKind.movie,
  title: code,
  subtitle: '',
  body: '',
  movieCode: code,
);

void main() {
  test('studio control is distinct from same-name label and movie', () {
    final controls = JavbusParser.favoriteControls(
      page(
        moviePage().replaceFirst(
          '</div>',
          '<p><a href="/label/demo">虚构制作商</a><span class="mypointer" value="label-opaque" title="取消收藏"></span></p></div>',
        ),
        path: '/DEMO-001',
      ),
    );
    expect(controls[maker.id]!.code, 'studio-opaque');
    expect(controls['javbus:label:demo']!.code, 'label-opaque');
    expect(controls['javbus:movie:DEMO-001']!.code, 'movie-opaque');
  });
  test('maker list reads empty/nonempty and rejects unknown or cross-category pagination', () async {
    final site = MakerSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final remote = SiteFavorites(auth, TestCatalogRepository());
    expect(await remote.fetchMakers(), isEmpty);
    site.makerSelected = true;
    expect((await remote.fetchMakers()).single.id, maker.id);
    expect((await remote.fetchMakers()).single.name, maker.name);
    site.badPager = true;
    await expectLater(remote.fetchMakers(), throwsA(isA<CatalogFailure>()));
    site.badPager = false;
    site.badPage = true;
    await expectLater(remote.fetchMakers(), throwsA(isA<CatalogFailure>()));
  });
  test('ambiguous toggle verifies exact maker without replay; unconfirmed write fails', () async {
    final site = MakerSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final remote = SiteFavorites(auth, TestCatalogRepository());
    await remote.setMaker(maker, 'https://www.javbus.com/DEMO-001', true);
    expect(site.makerWrites, 1);
    await remote.setMaker(maker, 'https://www.javbus.com/DEMO-001', true);
    expect(site.makerWrites, 1);
    site.failBeforeWrite = true;
    await expectLater(
      remote.setMaker(maker, 'https://www.javbus.com/DEMO-001', false),
      throwsA(isA<CatalogFailure>()),
    );
    expect(site.makerWrites, 2);
    expect(auth.client.favoriteWrites, 0);
    expect(site.selected, isFalse); // Movie favorite untouched.
  });
  test(
    'prefixes use only recognized loaded codes, sorted by sample frequency',
    () {
      expect(
        recentMakerPrefixes(
          [
            'DEMO-001',
            'TEST-002',
            'DEMO-003',
            'AB-123',
            'unknown',
            '123-456',
            'hey 1080p',
          ].map(work).toList(),
        ),
        ['DEMO', 'TEST', 'AB'],
      );
    },
  );
  test('maker settings persist separately; failed refresh preserves selection and unfollow clears it', () async {
    final site = MakerSite()..makerSelected = true;
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final repository = TestCatalogRepository(), store = MemoryStore();
    final container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        catalogProvider.overrideWithValue(repository),
        localStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    await container.read(profileProvider.future);
    await container.read(makerFollowsProvider.future);
    final c = container.read(makerFollowsProvider.notifier);
    await c.refresh();
    await c.select(maker.id);
    await c.rename(maker.id, '我的片商');
    await c.rememberPrefixes(maker.id, [work('DEMO-001')]);
    site.badPage = true;
    await expectLater(c.refresh(), throwsA(isA<CatalogFailure>()));
    expect(
      container.read(makerFollowsProvider).requireValue.selected,
      maker.id,
    );
    expect(await store.favorites(owner: auth.user!.owner), isEmpty);
    container.invalidate(makerFollowsProvider);
    final restored = await container.read(makerFollowsProvider.future);
    expect(restored.entries[maker.id]!.displayName, '我的片商');
    expect(restored.entries[maker.id]!.prefixes, ['DEMO']);
    site.badPage = false;
    await container
        .read(makerFollowsProvider.notifier)
        .setFollow(maker, 'https://www.javbus.com/DEMO-001', false);
    expect(container.read(makerFollowsProvider).requireValue.selected, isNull);
    expect(
      container
          .read(makerFollowsProvider)
          .requireValue
          .entries[maker.id]!
          .alias,
      '我的片商',
    );
    await auth.logout();
    site.expired = false;
    await container.pump();
    site.uid = '43';
    await auth.beginLogin();
    await auth.login(
      username: '虚构用户',
      password: 'fixture-password',
      captcha: 'DEMO',
    );
    await container.pump();
    expect(
      (await container.read(makerFollowsProvider.future)).entries,
      isEmpty,
    );
  });
}
