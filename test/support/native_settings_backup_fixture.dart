// Test-only native harness. Production pages, SQLite and document bridge remain real.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:jnext/app/launch_ready.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/backup/backup_data.dart';
import 'package:jnext/features/backup/backup_platform.dart';
import 'package:jnext/features/local_media/local_media_repository.dart';
import 'package:crypto/crypto.dart';
import 'package:jnext/features/backup/backup_repository.dart';
import 'package:jnext/features/backup/backup_page.dart';
import 'package:jnext/features/forum/saved_images_repository.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/features/profile/site_account.dart';
import 'package:jnext/features/profile/site_profile_provider.dart';
import 'package:jnext/features/profile/settings_center.dart';
import 'package:jnext/features/profile/settings_components.dart';
import 'package:jnext/shared/data/local_backup_store.dart';
import 'package:jnext/shared/data/local_store.dart';
import 'package:jnext/shared/data/site_links.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/shared/widgets/app_feedback.dart';
import 'package:jnext/features/update/app_update.dart';
import 'package:jnext/features/update/update_about_page.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/features/javdb/supplement_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support.dart' show TestCatalogRepository;
import 'settings_update_fixture.dart';

export 'package:jnext/features/backup/backup_background.dart'
    show backupBackgroundMain;

class FixtureProfile extends ProfileController {
  @override
  Future<ProfileState> build() async => const ProfileState('javbus:user:123', {
    'uid': '123',
    'name': '示例用户',
    'sessionValid': false,
  });
}

const imagePixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPYsGHDfwAHNAMQla594gAAAABJRU5ErkJggg==';

class FixtureForum implements ForumReadRepository, ForumSnapshots, ForumClock {
  Completer<ForumThreadPage> pending = Completer();
  @override
  DateTime? siteNow;
  ForumThreadPage page({bool calibrated = false}) => ForumThreadPage(
    const CatalogItem(
      id: 'javbus:post:101',
      kind: ContentKind.post,
      title: 'QA time presentation',
      subtitle: '',
      body: '',
    ),
    [
      ForumReply(
        id: '201',
        author: 'QA author',
        body: 'Synthetic content for time presentation verification.',
        floor: 1,
        time: '2026-12-2 19:59',
        pageUri: Uri.parse('https://www.javbus.com/forum/thread-101-1-1.html'),
        content: const [
          ForumBlock(
            spans: [ForumInline('Synthetic text for copy verification.')],
          ),
        ],
      ),
    ],
    uri: Uri.parse('https://www.javbus.com/forum/thread-101-1-1.html'),
    serverTime: calibrated ? DateTime.utc(2026, 12, 2, 12) : null,
    timeOffset: calibrated ? const Duration(hours: 8) : null,
  );
  @override
  Future<ForumThreadPage?> cachedThread(String id, {Uri? pageUrl}) async =>
      page();
  @override
  Future<ForumThreadPage> thread(
    String id, {
    Uri? pageUrl,
    String? pid,
    CancelToken? cancelToken,
  }) => pending.future;
  @override
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl}) async =>
      const ContentPage([], null);
  @override
  Future<ForumCommentPage> comments(
    String id,
    String pid,
    Uri pageUrl, {
    CancelToken? cancelToken,
  }) async => const ForumCommentPage([]);
  @override
  CatalogItem? find(String id) => id == page().item.id ? page().item : null;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance(),
      store = SqliteLocalStore();
  const platform = BackupPlatform();
  final info = await platform.workspace();
  final root = Directory(info['path'] as String);
  final images = SavedImagesRepository(
    store,
    () async => Directory(info['imagesPath'] as String),
  );
  if (!prefs.containsKey('fixture-seeded')) {
    await store.writeRecord(
      'local-media/index-v1',
      jsonEncode({
        'directories': [
          const MediaDirectory(
            'content://example.invalid/one',
            '示例目录一',
          ).toJson(),
          const MediaDirectory(
            'content://example.invalid/two',
            '示例目录二',
          ).toJson(),
        ],
        'videos': [],
        'matches': {},
      }),
    );
    await images.add(
      'javbus:user:123',
      const ImagePostSource(
        id: 'javbus:post:1',
        title: '虚构示例帖子',
        author: '示例作者',
      ),
      'https://example.invalid/one.png',
      base64Decode(imagePixel),
    );
    await images.add(
      'javbus:user:456',
      const ImagePostSource(
        id: 'javbus:post:2',
        title: '另一个账号的虚构帖子',
        author: '示例作者',
      ),
      'https://example.invalid/two.png',
      base64Decode(imagePixel),
    );
    await prefs.setBool('fixture-seeded', true);
  }
  final forum = FixtureForum();
  final container = ProviderContainer(
    overrides: [
      preferencesProvider.overrideWithValue(prefs),
      localStoreProvider.overrideWithValue(store),
      catalogProvider.overrideWithValue(TestCatalogRepository()),
      supplementAvailableProvider.overrideWithValue(true),
      appUpdateProvider.overrideWith(SettingsUpdateFixture.new),
      forumReadRepositoryProvider.overrideWithValue(forum),
      siteLinksProvider.overrideWithValue(SiteLinks(prefs, JavbusClient())),
      profileProvider.overrideWith(FixtureProfile.new),
      siteProfileProvider('123').overrideWith(
        (_) async => const SiteProfile('123', '示例用户', {
          'UID': '123',
          '用户组': '普通用户',
          '性别': '保密',
          '注册时间': '2024-05-18',
          '最后访问': '2026-12-22 09:42',
          '在线时间': '128 小时',
          '统计信息': '好友数 12 | 主题数 37 | 回帖数 284 | 精华数 3 | 分享数 9',
          '个人签名': '记录喜欢的作品，整理自己的收藏。',
          '积分': '1623',
          '里程': '1280',
          '金钱': '86',
          '阅读权限': '10',
        }),
      ),
    ],
  );
  final repo = container.read(backupRepositoryProvider);
  var executing = false;
  Timer.periodic(const Duration(milliseconds: 500), (_) async {
    final command = File('${root.path}/qa-command.json');
    if (executing || !await command.exists()) return;
    executing = true;
    try {
      final op =
          jsonDecode(await command.readAsString()) as Map<String, dynamic>;
      await command.delete();
      await repo.load();
      if (op['action'] == 'system-info') {
        final state = container.read(appInfoProvider);
        final native = await container
            .read(platformActionsProvider)
            .systemInfo();
        await File('${root.path}/qa-result.json').writeAsString(
          jsonEncode({
            'ok': true,
            'nonce': op['nonce'],
            'provider': state.toString(),
            'native': native,
          }),
        );
      } else if (op['action'] == 'metrics') {
        BuildContext? target;
        void visit(Element element) {
          if (element.widget is SettingsCenter) target = element;
          element.visitChildElements(visit);
        }

        WidgetsBinding.instance.rootElement!.visitChildElements(visit);
        final media = MediaQuery.of(target!);
        await File('${root.path}/qa-result.json').writeAsString(
          jsonEncode({
            'ok': true,
            'nonce': op['nonce'],
            'width': media.size.width,
            'height': media.size.height,
            'dpr': media.devicePixelRatio,
            'fontScale': media.textScaler.scale(15) / 15,
            'twoPane': SettingsMetrics.wide(target!),
          }),
        );
      } else if (op['action'] == 'update-state') {
        (container.read(appUpdateProvider.notifier) as SettingsUpdateFixture)
            .show(op['phase'] as String);
        await File('${root.path}/qa-result.json')
            .writeAsString(jsonEncode({'ok': true, 'nonce': op['nonce']}));
      } else if (op['action'] == 'clock-reset') {
        forum.pending = Completer();
        forum.siteNow = op['warm'] == true
            ? DateTime.utc(2026, 12, 2, 20)
            : null;
        await File('${root.path}/qa-result.json')
            .writeAsString(jsonEncode({'ok': true, 'nonce': op['nonce']}));
      } else if (op['action'] == 'clock-complete') {
        forum.siteNow = DateTime.utc(2026, 12, 2, 20);
        forum.pending.complete(forum.page(calibrated: true));
        await File('${root.path}/qa-result.json')
            .writeAsString(jsonEncode({'ok': true, 'nonce': op['nonce']}));
      } else if (op['action'] == 'feedback') {
        BuildContext? target;
        void visit(Element element) {
          if (element.widget is BackupPage ||
              element.widget is BackupPlanEditor) {
            target = element;
          }
          element.visitChildElements(visit);
        }

        WidgetsBinding.instance.rootElement!.visitChildElements(visit);
        showAppFeedback(
          target!,
          op['message'] as String,
          kind: AppFeedbackKind.values.byName(op['kind'] as String),
        );
        await File('${root.path}/qa-result.json')
            .writeAsString(jsonEncode({'ok': true, 'nonce': op['nonce']}));
      } else if (op['action'] == 'route') {
        GoRouter? router;
        void visit(Element element) {
          router ??= GoRouter.maybeOf(element);
          if (router == null) element.visitChildElements(visit);
        }

        WidgetsBinding.instance.rootElement!.visitChildElements(visit);
        router!.go(op['route'] as String);
        await WidgetsBinding.instance.endOfFrame;
        await File('${root.path}/qa-result.json')
            .writeAsString(jsonEncode({'ok': true, 'nonce': op['nonce']}));
      } else if (op['action'] == 'roundtrip') {
        final p = repo.plans.first;
        await repo.export(p);
        // Exercise the actual system picker for the newly exported archive.
        final bundle = await repo.inspect();
        if (bundle == null) throw StateError('picker cancelled');
        final before = await store.backupSnapshot();
        final saved = await images.list('javbus:user:123');
        for (final image in saved) {
          await (await images.file('javbus:user:123', image)).delete();
          await store.writeRecord(
            'saved-images/${backupScope('javbus:user:123')}/${image.file}',
            null,
          );
        }
        await store.writeRecord('local-media/index-v1', null);
        final report = await repo.restore(
          bundle,
          bundle.modules.keys.toSet(),
          videoFolder: p.folder,
        );
        final repeat = await repo.restore(
          bundle,
          bundle.modules.keys.toSet(),
          videoFolder: p.folder,
        );
        final restored = await images.list('javbus:user:123');
        if (restored.length != saved.length ||
            (await (await images.file(
                  'javbus:user:123',
                  restored.first,
                )).readAsBytes()).length !=
                base64Decode(imagePixel).length) {
          throw StateError('image roundtrip mismatch');
        }
        if ((await images.list('javbus:user:456')).length != 1) {
          throw StateError('owner isolation');
        }
        // Real SQLite compare-and-swap must abort the whole transaction.
        await store.writeRecord('qa-cas', 'new');
        try {
          await store.mergeBackup(
            const LocalBackupSnapshot(
              records: {'qa-must-not-commit': 'bad'},
              replacements: {'qa-cas': (before: 'old', after: 'bad')},
            ),
          );
          throw StateError('CAS unexpectedly committed');
        } catch (_) {
          if (await store.readRecord('qa-must-not-commit') != null) rethrow;
        }
        await repo.discard(bundle);
        await File('${root.path}/qa-result.json').writeAsString(
          jsonEncode({
            'ok': true,
            'report': report,
            'repeat': repeat,
            'beforeRecords': before.records.length,
            'accountIsolation': true,
            'sqliteAtomicRollback': true,
            'videoRecords': (await store.readRecord('local-media/index-v1')),
          }),
        );
      } else if (op['action'] == 'long-name') {
        final p = repo.plans.first, source = File('${root.path}/fixture.mp4');
        final group = await platform.beginRestore(
          p.folder,
          'long-name-fixture',
        );
        final hash = (await sha256.bind(source.openRead()).first).toString();
        final restored = await platform.restoreVideo(
          group,
          source.path,
          '${List.filled(95, '示例').join()}.mp4',
          hash,
          '${root.path}/fixture-never-cancel',
        );
        if (!(restored['file'] as String).endsWith('.mp4')) {
          throw StateError('extension was truncated');
        }
        if (!await platform.mediaAvailable(
          restored['directory'] as String,
          restored['file'] as String,
        )) {
          throw StateError('restored name not readable');
        }
        await platform.rollbackRestore(group);
        await File('${root.path}/qa-result.json').writeAsString(
          jsonEncode({'ok': true, 'longNameRetainsExtension': true}),
        );
      } else if (op['action'] == 'probe') {
        final raw = jsonDecode(
          (await store.readRecord('local-media/index-v1'))!,
        ) as Map<String, dynamic>;
        final video = LocalVideo.fromJson(
          Map<String, dynamic>.from(raw['videos'].first as Map),
        );
        final lease = await platform.openMedia(video.directory, video.file);
        final stat = await File(lease['path'] as String).stat();
        await File('${root.path}/qa-result.json').writeAsString(
          jsonEncode({
            'ok': true,
            'opened': lease,
            'type': stat.type.toString(),
            'size': stat.size,
            'exists': await File(lease['path'] as String).exists(),
            'hash':
                (await sha256
                        .bind(File(lease['path'] as String).openRead())
                        .first)
                    .toString(),
          }),
        );
        await platform.closeMedia(lease['lease'] as String);
      } else if (op['action'] == 'seed-video') {
        final p = repo.plans.first, source = File('${root.path}/fixture.mp4');
        final hash = (await sha256.bind(source.openRead()).first).toString();
        final group = await platform.beginRestore(
          p.folder,
          'fixture-video-seed',
        );
        final restored = await platform.restoreVideo(
          group,
          source.path,
          'fixture.mp4',
          hash,
          '${root.path}/fixture-never-cancel',
        );
        await platform.finishRestore(group);
        final video = LocalVideo(
          directory: restored['directory'] as String,
          file: restored['file'] as String,
          name: 'fixture.mp4',
          parent: group['name'] as String,
          bytes: restored['bytes'] as int,
          bindings: const {
            'javbus:user:123': 'javdb:movie:fixture',
            'javbus:user:456': 'javbus:movie:other',
          },
        );
        await store.writeRecord(
          'local-media/index-v1',
          jsonEncode({
            'directories': [
              {'token': video.directory, 'name': video.parent},
            ],
            'videos': [video.toJson()],
            'matches': {},
            'filmGroups': {
              'javbus:user:123': [
                {
                  'id': 'fixture-group',
                  'name': '示例影片组',
                  'files': [video.id],
                },
              ],
            },
          }),
        );
        await store.writeRecord('local-media/progress/${video.id}', '1536');
        await repo.savePlan(
          p.change({
            'modules': ['saved_images', 'local_media', 'settings'],
            'owners': ['device', 'javbus:user:123'],
            'automatic': false,
          }),
        );
        await File('${root.path}/qa-result.json')
            .writeAsString(jsonEncode({'ok': true, 'seeded': video.id}));
      } else if (op['action'] == 'auto') {
        final p = repo.plans.first.change({'automatic': true});
        await repo.savePlan(p);
        final saved = repo.plans.first.change({
          'scheduledAt': DateTime.now()
              .subtract(const Duration(seconds: 1))
              .toUtc()
              .toIso8601String(),
        });
        await store.writeRecord(
          'backup/plan/${saved.id}',
          jsonEncode(saved.toJson()),
        );
        await platform.schedule([saved]);
        await File('${root.path}/qa-result.json').writeAsString(
          jsonEncode({'ok': true, 'plan': saved.id, 'due': saved.scheduledAt}),
        );
      }
    } catch (e, st) {
      await File('${root.path}/qa-result.json').writeAsString(
        jsonEncode({
          'ok': false,
          'error': e.toString(),
          'stack': st.toString(),
        }),
      );
    } finally {
      executing = false;
    }
  });
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const LaunchReady(
        child: JNextApp(initialLocation: '/me/settings'),
      ),
    ),
  );
}
