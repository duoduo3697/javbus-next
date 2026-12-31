import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/profile/favorites_page.dart';
import 'package:jnext/features/profile/favorite_playlists.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

import 'support.dart';
import 'favorite_sort_test.dart' show SortCatalog;

const scope = (
  owner: 'javbus:guest',
  source: MovieSource.regular,
  supplement: null,
);
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('playlist writes preserve other scopes and reject stale or duplicate assignments', () async {
    final store = MemoryStore();
    final c = ProviderContainer(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        preferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
      ],
    );
    addTearDown(c.dispose);
    final provider = playlistsProvider(scope);
    c.listen(provider, (_, _) {});
    await c.read(provider.future);
    final actions = c.read(provider.notifier);
    await actions.save(name: '周末', members: {'A-1', 'B-2'});
    final first = c.read(provider).requireValue.single;
    await expectLater(
      actions.save(name: '重复', members: {'A-1'}),
      throwsA(isA<CatalogFailure>()),
    );
    await actions.save(previous: first, name: '改名', members: {'B-2'});
    await expectLater(
      actions.save(previous: first, name: '旧页面', members: {}),
      throwsA(isA<CatalogFailure>()),
    );
    final stored = await store.readRecord(playlistKey(scope));
    expect(FavoritePlaylist.decode(stored).single.name, '改名');
    for (final key in [
      (owner: 'javbus:user:1', source: scope.source, supplement: null),
      (owner: scope.owner, source: MovieSource.fc2, supplement: null),
      (owner: scope.owner, source: scope.source, supplement: 'javdb:user:2'),
    ]) {
      expect(await store.readRecord(playlistKey(key)), isNull);
    }
    await actions.save(
      previous: c.read(provider).requireValue.single,
      name: '改名',
      members: {},
    );
    expect(await store.readRecord(playlistKey(scope)), isNull);
  });

  testWidgets(
    'favorites search includes hidden members and preserves choices across filtering and dissolution',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(400, 844);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final items = [
        for (final n in [1, 2, 3, 4, 5])
          CatalogItem(
            id: 'javbus:movie:JNX-$n',
            kind: ContentKind.movie,
            title: '光影片$n',
            movieCode: 'JNX-$n',
            subtitle: '',
            body: '',
          ),
        const CatalogItem(
          id: 'javbus:actress:1',
          kind: ContentKind.actress,
          title: '星野光',
          subtitle: '',
          body: '',
        ),
        const CatalogItem(
          id: 'javbus:post:1',
          kind: ContentKind.post,
          title: '光影帖子',
          subtitle: '',
          body: '',
        ),
      ];
      final store = MemoryStore();
      for (final item in items) {
        await store.setFavorite(item.id, true, summary: item);
      }
      final c = ProviderContainer(
        overrides: [
          preferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
          localStoreProvider.overrideWithValue(store),
          catalogProvider.overrideWithValue(SortCatalog(items)),
          savedImagesRepositoryProvider.overrideWithValue(
            SavedImagesRepository(
              store,
              () async => throw StateError('图片目录离线'),
            ),
          ),
          savedImagesProvider.overrideWith(
            (_, owner) async => [
              SavedPostImage(
                file: 'cover.jpg',
                url: 'https://example.invalid/a.jpg',
                post: const ImagePostSource(
                  id: 'javbus:post:2',
                  title: '光影图片',
                  author: '示例',
                ),
                collected: DateTime(2026),
              ),
            ],
          ),
        ],
      );
      addTearDown(c.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: AppTheme.material(AppTheme.light),
            builder: (_, child) => FTheme(data: AppTheme.light, child: child!),
            home: const Scaffold(body: FavoritesPage()),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      Future<void> enter(String text) async {
        await t.enterText(find.byType(EditableText).last, text);
        await t.pumpAndSettle();
      }

      await tap(find.text('新建片单'));
      await enter('JNX1');
      await tap(find.text('光影片1'));
      await enter('JNX2');
      await tap(find.text('光影片2'));
      expect(find.text('已选 2 项'), findsOneWidget);
      await tap(find.text('下一步'));
      await enter('周末光影');
      await tap(find.text('保存'));
      expect(find.text('片单 · 2 部影片'), findsOneWidget);
      expect(find.text('光影片1'), findsNothing);
      await tap(find.byTooltip('搜索'));
      await enter('jnx1');
      expect(find.text('光影片1'), findsOneWidget);
      await enter('光');
      expect(find.text('周末光影'), findsOneWidget);
      await tap(find.text('查看全部 5'));
      expect(t.widget<ItemGrid>(find.byType(ItemGrid)).items, hasLength(5));
      await t.pageBack();
      await t.pumpAndSettle();
      await enter('星野');
      expect(find.text('星野光'), findsOneWidget);
      await enter('帖子');
      expect(find.text('光影帖子'), findsOneWidget);
      await enter('图片');
      expect(find.text('光影图片'), findsOneWidget);
      await enter('周末光影');
      await tap(find.text('周末光影'));
      expect(find.text('光影片2'), findsOneWidget);
      await tap(find.byTooltip('管理片单'));
      await tap(find.text('编辑成员'));
      await enter('JNX3');
      await tap(find.text('光影片3'));
      await tap(find.text('保存'));
      expect(find.text('3 部影片'), findsOneWidget);
      await tap(find.byTooltip('管理片单'));
      await tap(find.text('重命名'));
      await enter('改名后的周末光影');
      await tap(find.text('保存'));
      expect(find.text('改名后的周末光影'), findsOneWidget);
      await tap(find.byTooltip('管理片单'));
      await tap(find.text('解散片单'));
      await tap(find.text('解散'));
      expect(find.text('没有找到相关收藏'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('光影片1'), findsOneWidget);
      expect(await store.favorites(), hasLength(items.length));
    },
  );
}
