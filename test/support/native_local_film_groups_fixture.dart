// Manual native layout fixture. Build only in an isolated QA package; never
// replace the shared signed-in application or use this as a product entry.
import 'package:flutter/services.dart';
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
      kind: ContentKind.movie,
      title: '虚构影片 ${index + 1}',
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
          title: const Text('影片分组 · 离线夹具'),
          actions: [
            IconButton(
              tooltip: '切换主题',
              onPressed: () => setState(() => dark = !dark),
              icon: const Icon(FLucideIcons.sunMoon),
            ),
          ],
        ),
        body: const LocalMediaPage(),
      ),
    );
  }
}
