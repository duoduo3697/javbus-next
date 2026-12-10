import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/site_favorites.dart';
import 'package:jnext/features/library/maker_follows.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'auth_test.dart' show authenticated, MemorySession, moviePage;
import 'javbus_test.dart' show body;
import 'maker_follows_ui_test.dart' show MakerReviewSite, settle;
import 'support.dart';

const publisher = CatalogVendor(id: 'javbus:label:demo', name: '虚构发行商');

class PublisherSite extends MakerReviewSite {
  bool publisherSelected = false, rejectPublisher = false;
  int publisherWrites = 0;
  @override
  ResponseBody respond(RequestOptions r) {
    if (r.uri.path == '/DEMO-001') {
      return body(
        moviePage().replaceFirst(
          '<div class="info">',
          '<div class="info"><p><span class="header">发行商:</span><a href="/label/demo">虚构发行商</a><span class="mypointer" value="label-opaque" title="${publisherSelected ? '取消收藏' : '收藏'}"></span></p>',
        ),
      );
    }
    if (r.uri.path.startsWith('/member/') && r.uri.path.contains('sort=2')) {
      if (rejectPublisher) return body('unavailable', status: 503);
      return body(
        publisherSelected
            ? '<div id="waterfall"><a href="/label/demo"><div class="photo-info"><span>虚构发行商<button>有碼</button></span></div></a></div>'
            : '<h4>您目前沒有任何收藏</h4>',
      );
    }
    if (r.uri.path == '/ajax/addfavorite.php' &&
        r.uri.queryParameters['code'] == 'label-opaque') {
      publisherWrites++;
      if (!failBeforeWrite) publisherSelected = !publisherSelected;
      return body('unavailable', status: 503);
    }
    return super.respond(r);
  }
}

void main() {
  testWidgets('movie publisher heart submits and restores independently', (
    tester,
  ) async {
    final site = PublisherSite();
    final auth = (await tester.runAsync(
      () => authenticated(site, MemorySession()),
    ))!;
    addTearDown(auth.dispose);
    final store = MemoryStore();
    final repo = JavbusCatalogRepository(store, client: auth.client);
    final c = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(c.dispose);
    final item = (await tester.runAsync(() async {
      await c.read(profileProvider.future);
      await c.read(makerFollowsProvider.future);
      return repo.load('javbus:movie:DEMO-001');
    }))!;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: FTheme(
          data: AppTheme.light,
          child: MaterialApp(home: MovieDetail(item: item)),
        ),
      ),
    );
    await settle(tester);
    await tester.ensureVisible(find.byTooltip('收藏发行商'));
    await settle(tester);
    await tester.tap(find.byTooltip('收藏发行商'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await settle(tester);
    expect(site.publisherSelected, isTrue);
    expect(site.publisherWrites, 1);
    expect(find.byTooltip('取消收藏发行商'), findsOneWidget);
    await tester.tap(find.byTooltip('取消收藏发行商'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await settle(tester);
    expect(site.publisherSelected, isFalse);
    expect(site.publisherWrites, 2);
    expect(tester.takeException(), isNull);
  });

  test('publisher toggle verifies exact entity after ambiguous response and never retries POST', () async {
    final site = PublisherSite();
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final remote = SiteFavorites(auth, TestCatalogRepository());
    expect(await remote.fetchPublishers(), isEmpty);
    await remote.setPublisher(
      publisher,
      'https://www.javbus.com/DEMO-001',
      true,
    );
    expect(site.publisherWrites, 1);
    expect((await remote.fetchPublishers()).single.name, publisher.name);
    await remote.setPublisher(
      publisher,
      'https://www.javbus.com/DEMO-001',
      true,
    );
    expect(site.publisherWrites, 1);
    await remote.setPublisher(
      publisher,
      'https://www.javbus.com/DEMO-001',
      false,
    );
    expect(site.publisherWrites, 2);
    site.failBeforeWrite = true;
    await expectLater(
      remote.setPublisher(publisher, 'https://www.javbus.com/DEMO-001', true),
      throwsA(isA<CatalogFailure>()),
    );
    expect(site.publisherWrites, 3);
    await expectLater(
      remote.setMaker(publisher, 'https://www.javbus.com/DEMO-001', true),
      throwsA(isA<CatalogFailure>()),
    );
  });
  test('publisher favorites persist per account but cannot become a movie filter; failed sync retains cache', () async {
    final site = PublisherSite()..makerSelected = true;
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final store = MemoryStore();
    final c = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(TestCatalogRepository()),
      ],
    );
    addTearDown(c.dispose);
    await c.read(profileProvider.future);
    await c.read(makerFollowsProvider.future);
    final follows = c.read(makerFollowsProvider.notifier);
    await follows.refreshAll();
    await follows.select('javbus:studio:demo');
    await follows.setFollow(publisher, 'https://www.javbus.com/DEMO-001', true);
    expect(
      c.read(makerFollowsProvider).requireValue.selected,
      'javbus:studio:demo',
    );
    await expectLater(
      follows.select(publisher.id),
      throwsA(isA<CatalogFailure>()),
    );
    c.invalidate(makerFollowsProvider);
    expect(
      (await c.read(makerFollowsProvider.future))
          .entries[publisher.id]!
          .followed,
      isTrue,
    );
    site.rejectPublisher = true;
    await expectLater(
      c.read(makerFollowsProvider.notifier).refreshAll(),
      throwsA(isA<CatalogFailure>()),
    );
    expect(
      c.read(makerFollowsProvider).requireValue.entries[publisher.id]!.followed,
      isTrue,
    );
    expect(
      c.read(makerFollowsProvider).requireValue.selected,
      'javbus:studio:demo',
    );
  });
}
