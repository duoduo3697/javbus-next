// Manual native layout fixture. Build only in an isolated QA package; never
// replace the shared signed-in application or use this as a product entry.
import 'package:flutter/services.dart';

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/app/launch_ready.dart';
import 'package:jnext/features/local_media/local_media_page.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/features/profile/settings_pages.dart';
import 'package:jnext/features/profile/saved_images_page.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';

import '../support.dart';

const _owner = 'javbus:user:fixture';
const _directory = MediaDirectory('fixture', '虚构目录');
final _files = [
  for (var i = 0; i < 6; i++)
    LocalVideo(
      directory: 'fixture',
      file: '$i',
      name: '虚构影片_$i.mp4',
      parent: '',
      bytes: 100,
    ),
];
const _posters = [
  'Q927919',
  'Q2138984',
  'Q20968125',
  'Q272036',
  'Q739285',
  'Q498822',
];

class _Platform extends LocalMediaPlatform {
  @override
  Future<List<LocalVideo>> scan(MediaDirectory directory) async => _files;
}

class _Catalog extends TestCatalogRepository {
  @override
  CatalogItem? find(String id) {
    final index = int.tryParse(id.split(':').last);
    if (index == null || index < 0 || index >= _files.length) return null;
    return CatalogItem(
      id: id,
      kind: id.contains(':actress:')
          ? ContentKind.actress
          : id.contains(':post:')
          ? ContentKind.post
          : ContentKind.movie,
      title: id.contains(':actress:')
          ? '虚构演员 ${index + 1}'
          : id.contains(':post:')
          ? '周末影像与海边见闻 · 虚构帖子 ${index + 1}'
          : '虚构影片 ${index + 1}',
      subtitle: 'QA-00${index + 1}',
      body: '',
      movieCode: 'QA-00${index + 1}',
      movieSource: MovieSource.regular,
      coverUrl: 'https://example.test/poster/$index',
      pageUrl: 'https://example.test/movie/$index',
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({'movieCardGestureHint': true});
  final prefs = await SharedPreferences.getInstance();
  final media = LocalMediaRepository(MemoryStore(), _Platform());
  await media.add(_directory);
  await media.scan(_directory);
  final catalog = _Catalog();
  final store = media.store as MemoryStore;
  store.histories['movie'] = [for (var i = 0; i < 6; i++) 'javbus:movie:$i'];
  store.histories['post'] = [for (var i = 0; i < 6; i++) 'javbus:post:$i'];
  // Keep one stable local directory for this disposable, isolated application.
  final dir = await Directory.systemTemp.createTemp('jnext-card-images-');
  final images = SavedImagesRepository(store, () async => dir);
  for (var i = 0; i < 6; i++) {
    await images.add(
      'javbus:guest',
      const ImagePostSource(
        id: 'javbus:post:0',
        title: '虚构图片主题',
        author: '虚构作者',
      ),
      'https://example.test/image/$i.webp',
      (await rootBundle.load('assets/guest/posters/${_posters[i]}.webp')).buffer
          .asUint8List(),
    );
  }
  for (var i = 0; i < _files.length; i++) {
    final id = 'javbus:movie:$i';
    await media.bind(_files[i].id, _owner, id, summary: catalog.find(id));
  }
  await media.saveFilmGroup(_owner, '周末片单', {
    _files[0].id,
    _files[1].id,
    _files[2].id,
  });
  await media.saveFilmGroup(_owner, '单部影片', {_files[3].id});
  runApp(
    ProviderScope(
      overrides: [
        localMediaProvider.overrideWithValue(media),
        localStoreProvider.overrideWithValue(media.store),
        localMediaOwnerProvider.overrideWithValue(_owner),
        catalogProvider.overrideWithValue(catalog),
        preferencesProvider.overrideWithValue(prefs),
        savedImagesRepositoryProvider.overrideWithValue(images),
        catalogMediaLoaderProvider.overrideWithValue((uri, _, _) async {
          final index = int.parse(uri.pathSegments.last);
          return (await rootBundle.load(
            'assets/guest/posters/${_posters[index]}.webp',
          )).buffer.asUint8List();
        }),
      ],
      child: const _Fixture(),
    ),
  );
}

class _Fixture extends StatefulWidget {
  const _Fixture();
  @override
  State<_Fixture> createState() => _FixtureState();
}

class _FixtureState extends State<_Fixture> {
  bool dark = false;
  int scene = 0;
  @override
  Widget build(BuildContext context) {
    final theme = dark ? AppTheme.dark : AppTheme.light;
    return MaterialApp(
      theme: AppTheme.material(theme),
      localizationsDelegates: FLocalizations.localizationsDelegates,
      supportedLocales: FLocalizations.supportedLocales,
      builder: (_, child) => LaunchReady(
        child: FTheme(data: theme, child: child!),
      ),
      home: Scaffold(
        appBar: AppBar(
          title: Text(['影片分组', '影片排行', '演员排行', '图片收藏', '浏览历史', '帖子历史'][scene]),
          actions: [
            PopupMenuButton<int>(
              tooltip: '场景',
              onSelected: (v) => setState(() => scene = v),
              itemBuilder: (_) => [
                for (var i = 0; i < 6; i++)
                  PopupMenuItem(
                    value: i,
                    child: Text(
                      ['影片分组', '影片排行', '演员排行', '图片收藏', '浏览历史', '帖子历史'][i],
                    ),
                  ),
              ],
            ),
            IconButton(
              tooltip: '切换主题',
              onPressed: () => setState(() => dark = !dark),
              icon: const Icon(FLucideIcons.sunMoon),
            ),
          ],
        ),
        body: switch (scene) {
          0 => const LocalMediaPage(),
          1 || 2 => CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: ItemGrid(
                  items: [
                    for (var i = 0; i < 6; i++)
                      _Catalog().find(
                        'javbus:${scene == 1 ? 'movie' : 'actress'}:$i',
                      )!,
                  ],
                  showRank: true,
                ),
              ),
            ],
          ),
          3 => const SavedImagesPage(),
          4 => const HistoryList(kind: 'movie'),
          _ => const HistoryList(kind: 'post'),
        },
      ),
    );
  }
}
