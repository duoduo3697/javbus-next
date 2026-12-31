import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/features/library/javbus_client.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/features/profile/site_daily_check.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_test.dart' show ActorFallbackSite, MemorySession, authenticated;
import 'javbus_test.dart' show FixtureAdapter, client;
import 'support.dart';

class _Daily extends SiteDailyCheck {
  @override
  String? build() => null;
}

class _Gate extends FixtureAdapter {
  _Gate(super.respond, this.path);
  final String path;
  final resume = Completer<void>();
  bool started = false;
  bool cancelled = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final response = await super.fetch(options, requestStream, cancelFuture);
    if (!started && options.uri.path.startsWith(path)) {
      started = true;
      cancelFuture?.then((_) => cancelled = true);
      await resume.future;
    }
    return response;
  }
}

class _Site extends ActorFallbackSite {
  _Site(String path) {
    gate = _Gate(respond, path);
  }
  late final _Gate gate;

  @override
  JavbusClient transport() {
    if (adapters.isNotEmpty) return super.transport();
    adapters.add(gate);
    return client(gate);
  }

  List<String> get checks => [
    for (final r in calls)
      if (r.uri.path.startsWith('/DEMO-') || r.uri.path.startsWith('/search/'))
        r.uri.path.startsWith('/search/') ? 'search' : r.uri.path,
  ];
}

class _Store extends MemoryStore {
  int observations = 0;
  @override
  Future<void> observeFavorites(
    String owner,
    Map<String, bool> states,
    Map<String, CatalogItem> entities,
  ) {
    observations++;
    return super.observeFavorites(owner, states, entities);
  }
}

const id = 'javbus:actress:alpha';

void main() {
  late _Site site;
  late _Store store;
  late ProviderContainer providers;
  late JavbusCatalogRepository catalog;

  Future<void> launch(
    WidgetTester tester,
    String block, {
    Size size = const Size(412, 892),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    site = _Site(block);
    store = _Store();
    final login = authenticated(site, MemorySession());
    await tester.pump(const Duration(milliseconds: 10));
    final auth = await login
      ..loginRevision = null;
    addTearDown(auth.dispose);
    catalog = JavbusCatalogRepository(store, client: auth.client);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          authRepositoryProvider.overrideWithValue(auth),
          localStoreProvider.overrideWithValue(store),
          catalogProvider.overrideWithValue(catalog),
          siteDailyCheckProvider.overrideWith(_Daily.new),
          catalogMediaLoaderProvider.overrideWithValue(
            (_, _, _) async => throw const CatalogFailure('测试图片不可用'),
          ),
        ],
        child: const JNextApp(initialLocation: '/favorites'),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    providers = ProviderScope.containerOf(context);
    GoRouter.of(context).push('/item/$id');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 100));
    if (block != '/star/') expect(find.byType(ActressDetail), findsOneWidget);
    expect(site.gate.started, isTrue);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ActressDetail), findsNothing);
  }

  for (final size in [const Size(412, 892), const Size(1280, 800)]) {
    testWidgets('dismissing filters keeps the actor lookup alive at $size', (
      tester,
    ) async {
      await launch(tester, '/DEMO-002', size: size);
      await tester.tap(find.byTooltip('筛选影片'));
      await tester.pumpAndSettle();
      expect(find.text('已有磁力'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ActressDetail), findsOneWidget);
      expect(site.gate.cancelled, isFalse);
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      expect(site.checks, ['/DEMO-002', 'search', '/DEMO-001']);
      expect(store.observations, 1);
    });
  }

  testWidgets('an abandoned queued observation never starts a film request', (
    tester,
  ) async {
    await launch(tester, '/DEMO-002');
    final item = providers.read(catalogDetailProvider(id)).requireValue!;
    final cancel = providers
        .read(favoritesProvider.notifier)
        .observeDetail(item);
    cancel!();
    site.gate.resume.complete();
    await tester.pumpAndSettle();
    expect(site.checks, ['/DEMO-002', 'search', '/DEMO-001']);
    expect(store.observations, 1);
  });

  testWidgets(
    'a profile received during the exit animation cannot start a lookup',
    (tester) async {
      await launch(tester, '/star/');
      await tester.binding.handlePopRoute();
      await tester.pump();
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      expect(site.gate.cancelled, isFalse);
      expect(site.checks, isEmpty);
      expect(store.observations, 0);
    },
  );

  testWidgets(
    'the next actor action does not wait for the previous page’s shared search',
    (tester) async {
      await launch(tester, '/search/');
      await leave(tester);
      const linked = CatalogItem(
        id: id,
        kind: ContentKind.actress,
        title: '林间',
        body: '',
        subtitle: '',
        favoritePageUrl: '$javbusOrigin/DEMO-001',
      );
      final action = providers
          .read(favoritesProvider.notifier)
          .toggle(id, item: linked, value: true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(site.posts, 1);
      expect(site.gate.cancelled, isFalse);
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      await action;
      expect(site.actress, isTrue);
      expect(site.checks, ['/DEMO-002', 'search', '/DEMO-001', '/DEMO-001']);
      expect(store.observations, 0);
    },
  );

  testWidgets(
    'leaving actor detail stops the pending film and the remaining search',
    (tester) async {
      await launch(tester, '/DEMO-002');
      await leave(tester);
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      expect(site.checks, ['/DEMO-002']);
      expect(site.gate.cancelled, isTrue);
      expect(store.observations, 0);
      expect(site.posts, 0);
    },
  );

  testWidgets(
    'a shared search completes for its other reader but cannot start another candidate after pop',
    (tester) async {
      await launch(tester, '/search/');
      final shared = catalog.fetch(
        const FeedQuery(ContentKind.movie, keyword: '林间'),
        0,
      );
      await leave(tester);
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      expect((await shared).items, isNotEmpty);
      expect(site.gate.cancelled, isFalse);
      expect(site.checks, ['/DEMO-002', 'search']);
      expect(store.observations, 0);
    },
  );

  testWidgets(
    'leaving before the exact film returns cannot update local favorites',
    (tester) async {
      await launch(tester, '/DEMO-001');
      await leave(tester);
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      expect(store.observations, 0);
      expect(site.posts, 0);
    },
  );

  testWidgets(
    'refresh releases the previous film and observes only the new response',
    (tester) async {
      await launch(tester, '/DEMO-002');
      final detail = tester.widget<ActressDetail>(find.byType(ActressDetail));
      final refresh = detail.refreshActor!();
      await tester.pumpAndSettle();
      await refresh;
      expect(site.gate.cancelled, isTrue);
      expect(store.observations, 1);
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      expect(site.checks, ['/DEMO-002', '/DEMO-002', 'search', '/DEMO-001']);
      expect(store.observations, 1);
    },
  );

  testWidgets(
    'an explicit favorite queued behind a lookup still submits once after leaving',
    (tester) async {
      await launch(tester, '/DEMO-002');
      final item = providers.read(catalogDetailProvider(id)).requireValue!;
      final action = providers
          .read(favoritesProvider.notifier)
          .toggle(id, item: item, value: true);
      await leave(tester);
      site.gate.resume.complete();
      await tester.pumpAndSettle();
      await action;
      expect(site.posts, 1);
      expect(site.actress, isTrue);
      expect(store.observations, 0);
      expect(store.savedFor('javbus:user:42'), contains(id));
    },
  );
}
