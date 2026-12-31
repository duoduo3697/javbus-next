import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/site_favorites.dart';
import 'package:jnext/features/library/javbus_parser.dart';
import 'package:jnext/features/library/maker_follows.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_test.dart' show authenticated, MemorySession;
import 'javbus_test.dart' show page;
import 'maker_follows_ui_test.dart' show MakerReviewSite;
import 'support.dart';

const series = CatalogVendor(id: 'javbus:series:demo', name: '虚构系列');
void main() {
  test('series controls, list category and ambiguous write stay independent of studio with same ID', () async {
    final site = MakerReviewSite()..makerSelected = true;
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final remote = SiteFavorites(auth, TestCatalogRepository());
    expect((await remote.fetchSeries()).single.id, series.id);
    expect((await remote.fetchSeries()).single.name, series.name);
    expect((await remote.fetchMakers()).single.id, 'javbus:studio:demo');
    final response = await auth.client.get(
      Uri.parse('https://www.javbus.com/DEMO-001'),
    );
    final controls = JavbusParser.favoriteControls(response);
    expect(controls[series.id]!.code, 'series-opaque');
    expect(controls['javbus:studio:demo']!.code, 'studio-opaque');
    await remote.setSeries(series, 'https://www.javbus.com/DEMO-001', false);
    expect(site.seriesWrites, 1);
    expect(site.makerSelected, isTrue);
    expect(await remote.fetchSeries(), isEmpty);
    await remote.setSeries(series, 'https://www.javbus.com/DEMO-001', false);
    expect(site.seriesWrites, 1);
    site.failBeforeWrite = true;
    await expectLater(
      remote.setSeries(series, 'https://www.javbus.com/DEMO-001', true),
      throwsA(isA<CatalogFailure>()),
    );
    expect(site.seriesWrites, 2);
    expect(
      JavbusParser.favoriteControls(
        page(
          response.source!.replaceAll('/series/demo', '/label/demo'),
          path: '/DEMO-001',
        ),
      ),
      isNot(contains(series.id)),
    );
  });
  test('series sync preserves studio hints and source selection; failed apply retains range and selection', () async {
    SharedPreferences.setMockInitialValues({'library.movieRange': 'all'});
    final prefs = await SharedPreferences.getInstance();
    final site = MakerReviewSite()..makerSelected = true;
    final auth = await authenticated(site, MemorySession());
    addTearDown(auth.dispose);
    final store = MemoryStore();
    final container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        preferencesProvider.overrideWithValue(prefs),
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(TestCatalogRepository()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(profileProvider.future);
    await container.read(makerFollowsProvider.future);
    final c = container.read(makerFollowsProvider.notifier);
    final beforeRefresh = site.calls.toSet();
    await c.refreshAll();
    final paths = site.calls
        .where((r) => !beforeRefresh.contains(r))
        .map((r) => r.uri.path);
    expect(paths.where((p) => p == '/forum/'), hasLength(1));
    expect(paths.where((p) => p == '/'), hasLength(1));
    expect(paths.where((p) => p.startsWith('/member/')), hasLength(3));
    await c.rename('javbus:studio:demo', '我的片商');
    await c.rename(series.id, '我的系列');
    await c.select(series.id);
    await c.refresh();
    expect(
      container.read(makerFollowsProvider).requireValue.selected,
      series.id,
    );
    site.rejectSeries = true;
    await expectLater(c.refreshAll(), throwsA(isA<CatalogFailure>()));
    expect(
      container
          .read(makerFollowsProvider)
          .requireValue
          .entries[series.id]!
          .followed,
      isTrue,
    );
    expect(
      container
          .read(makerFollowsProvider)
          .requireValue
          .entries['javbus:studio:demo']!
          .alias,
      '我的片商',
    );
    store.failWrites = true;
    await expectLater(
      container
          .read(movieRangeProvider.notifier)
          .select(
            MovieRange.magnet,
            beforePublish: () => c.select('javbus:studio:demo'),
          ),
      throwsA(isA<StateError>()),
    );
    expect(container.read(movieRangeProvider), MovieRange.all);
    expect(prefs.getString('library.movieRange'), 'all');
    expect(prefs.containsKey('library.bus.movieRange'), isFalse);
    expect(
      container.read(makerFollowsProvider).requireValue.selected,
      series.id,
    );
    store.failWrites = false;
    container.invalidate(makerFollowsProvider);
    expect(
      (await container.read(makerFollowsProvider.future))
          .entries[series.id]!
          .displayName,
      '我的系列',
    );
    await c.rename(series.id, '');
    expect(
      container
          .read(makerFollowsProvider)
          .requireValue
          .entries[series.id]!
          .displayName,
      '虚构系列',
    );
  });
}
