import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/state/feed_controller.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class ControlledRepository implements CatalogRepository {
  @override
  Future<List<CatalogItem>> summaries(Iterable<String> ids) async =>
      (await Future.wait(ids.map(summary))).whereType<CatalogItem>().toList();

  @override
  Future<List<MovieResource>> fetchResources(CatalogItem movie) async => [];
  final calls = <Completer<ContentPage>>[];
  final urls = <Uri?>[];
  @override
  Future<List<CatalogGenre>> fetchGenres() async => [];
  @override
  CatalogItem? find(String id) => null;
  @override
  Future<CatalogItem?> load(String id) async => find(id);
  @override
  Future<CatalogItem?> summary(String id) async => find(id);
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) {
    urls.add(pageUrl);
    final call = Completer<ContentPage>();
    calls.add(call);
    return call.future;
  }
}

const itemA = CatalogItem(
  id: 'javbus:movie:a',
  kind: ContentKind.movie,
  title: 'a',
  subtitle: '',
  body: '',
);
const itemB = CatalogItem(
  id: 'javbus:movie:b',
  kind: ContentKind.movie,
  title: 'b',
  subtitle: '',
  body: '',
);

void main() {
  test('a visible actress snapshot can be saved after its repository cache entry was evicted', () async {
    final store = MemoryStore();
    final container = ProviderContainer(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(ControlledRepository()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(favoritesProvider, (_, _) {});
    await container.read(profileProvider.future);
    await container.read(favoritesProvider.future);
    const actor = CatalogItem(
      id: 'javbus:actress:alpha',
      kind: ContentKind.actress,
      title: '当前资料',
      subtitle: '演员资料',
      body: '',

      pageUrl: 'https://www.javbus.com/star/alpha',
    );
    await container
        .read(favoritesProvider.notifier)
        .toggle(actor.id, item: actor);
    expect(await store.favorites(owner: 'javbus:guest'), {actor.id});
    expect(store.values['catalog-summary/${actor.id}'], contains('当前资料'));
  });
  test(
    'refresh discards a stale next page; failure preserves contents and cursor',
    () async {
      final repository = ControlledRepository();
      final feed = FeedController(
        repository,
        const FeedQuery(ContentKind.movie),
      );
      addTearDown(feed.dispose);
      final first = feed.refresh();
      repository.calls[0].complete(
        ContentPage(
          [itemA],
          1,
          nextUrl: Uri.parse('https://www.javbus.com/page/7'),
        ),
      );
      await first;
      final old = feed.loadMore();
      expect(repository.urls.last?.path, '/page/7');
      final refreshed = feed.refresh();
      repository.calls[2].complete(
        ContentPage(
          [itemB],
          1,
          nextUrl: Uri.parse('https://www.javbus.com/page/9'),
        ),
      );
      await refreshed;
      repository.calls[1].complete(const ContentPage([itemA], null));
      await old;
      expect(feed.items.map((e) => e.id), ['javbus:movie:b']);
      expect(feed.nextPage, 1);
      final failed = feed.loadMore();
      expect(repository.urls.last?.path, '/page/9');
      repository.calls[3].completeError(StateError('offline'));
      await failed;
      expect(feed.items.map((e) => e.id), ['javbus:movie:b']);
      expect(feed.nextPage, 1);
      expect(feed.error, isNotNull);
      final retry = feed.loadMore();
      expect(repository.urls.last?.path, '/page/9');
      repository.calls[4].complete(const ContentPage([itemB, itemA], null));
      await retry;
      expect(feed.items.map((e) => e.id), ['javbus:movie:b', 'javbus:movie:a']);
      expect(feed.nextPage, isNull);
    },
  );
  test('favorites serialize refresh and toggle; failed write cannot change confirmed state', () async {
    final store = MemoryStore();
    final container = ProviderContainer(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        catalogProvider.overrideWithValue(FavoriteTestCatalog()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(favoritesProvider, (_, _) {});
    await container.read(favoritesProvider.future);
    final controller = container.read(favoritesProvider.notifier);
    await Future.wait([
      controller.toggle('javbus:movie:a'),
      controller.refresh(),
      controller.toggle('javbus:actress:a'),
    ]);
    expect(await container.read(favoritesProvider.future), {
      'javbus:movie:a',
      'javbus:actress:a',
    });
    store.failWrites = true;
    await expectLater(controller.toggle('javbus:movie:a'), throwsStateError);
    expect(await container.read(favoritesProvider.future), {
      'javbus:movie:a',
      'javbus:actress:a',
    });
    store.failWrites = false;
    await controller.toggle('javbus:movie:a');
    expect(store.saved, {'javbus:actress:a'});
  });
  test(
    'device histories keep separate scopes and survive provider recreation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer create() => ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(prefs)],
      );
      final container = create();
      final history = container.read(historyProvider.notifier);
      await Future.wait([
        history.remember(SearchScope.library, ' 日落 '),
        history.remember(SearchScope.forum, '封面'),
        history.remember(SearchScope.library, '日落'),
      ]);
      expect(container.read(historyProvider)[SearchScope.library], ['日落']);
      await history.clear(SearchScope.library);
      container.dispose();
      final reopened = create();
      addTearDown(reopened.dispose);
      expect(reopened.read(historyProvider)[SearchScope.library], isEmpty);
      expect(reopened.read(historyProvider)[SearchScope.forum], ['封面']);
    },
  );
}

class FavoriteTestCatalog extends TestCatalogRepository {
  @override
  CatalogItem? find(String id) => CatalogItem(
    id: id,
    kind: id.startsWith('javbus:actress:')
        ? ContentKind.actress
        : ContentKind.movie,
    title: id,
    subtitle: '',
    body: '',
  );
}
