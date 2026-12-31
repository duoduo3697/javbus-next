import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/javdb/supplement_catalog.dart';
import 'package:jnext/features/library/actress_detail.dart';
import 'package:jnext/shared/data/cache_snapshots.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/data/disk_cache.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browse_test.dart';
import 'javdb_test.dart' show jsonBody;
import 'supplement_test.dart';
import 'supplement_ui_test.dart' show mount, settle, OrdinaryCatalog;
import 'support.dart';
import 'support/detail_alignment.dart';

Map<String, dynamic> actorData() => {
  'id': 'person',
  'name': '虚构演员',
  'name_zht': '虛構演員',
  'other_name': ['虚构艺名', '别名二', '虚构演员', '虚构艺名', null],
  'birthday': '2000-01-02',
  'age': 26,
  'blood_type': 'A',
  'birthplace': '虚构地区',
  'height': 165.0,
  'cup': 'D',
  'bust': 88,
  'waist': '60cm',
  'hips': '90',
  'twitter_id': 'fictional_public_handle',
  'instagram_id': 'fictional_long_public_handle_for_layout',
  'videos_count': 123,
};

class ActorProfileSite extends BrowseSite {
  bool failWorks = false;
  @override
  FutureOr<ResponseBody> respond(RequestOptions r) {
    if (r.uri.path == '/api/v1/actors/person') {
      return jsonBody({
        'actor': actorData(),
        'has_collected': false,
        'share_info': 'Fictional internal share metadata',
        'filter_tags': [],
        'tags': [],
      });
    }
    final filter = r.uri.queryParameters['filter_by'] ?? '';
    if (r.uri.path == '/api/v1/movies/tags' && filter.contains(':a:person')) {
      if (failWorks) {
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        );
      }
      return jsonBody({
        'movies': r.uri.queryParameters['page'] == '1'
            ? [
                movie(
                  filter.startsWith('4:')
                      ? 'anime1'
                      : filter.startsWith('3:')
                      ? 'sample'
                      : 'normal1',
                ),
              ]
            : [],
        'current_page': int.parse(r.uri.queryParameters['page']!),
      });
    }
    return super.respond(r);
  }
}

void main() {
  test('DB actor maps human profile fields into shared Bus presentation and snapshots', () {
    final item = SupplementCatalog.actor(actorData(), zone: 4);
    expect(item.id, 'javdb:actress:person:4');
    final fields = item.actressInfo!.fields;
    expect(fields['别名'], '虚构艺名、别名二');
    expect(fields['繁体名'], '虛構演員');
    expect(fields['生日'], '2000-01-02');
    expect(fields['年龄'], '26');
    expect(fields['身高'], '165cm');
    expect(fields['胸围'], '88cm');
    expect(fields['腰围'], '60cm');
    expect(fields['臀围'], '90cm');
    expect(fields['血型'], 'A');
    expect(fields['作品总数'], '123');
    expect(
      CacheSnapshots.decodeItem(CacheSnapshots.item(item)).actressInfo!.fields,
      fields,
    );
  });

  test('empty or unknown fields stay hidden; fallback names and genuine zero count survive', () {
    final raw = <String, dynamic>{
      'id': 'sparse',
      'name_zht': '虛構姓名',
      'other_name': ['虛構姓名', null, {}],
      'birthday': '0000-00-00',
      'age': 0,
      'height': '0cm',
      'waist': '--',
      'bust': 'NaN',
      'hips': -1,
      'cup': ' N/A ',
      'blood_type': false,
      'twitter_id': ' null ',
      'videos_count': 0,
    };
    final item = SupplementCatalog.actor(raw);
    expect(item.title, '虛構姓名');
    expect(item.actressInfo!.fields, {'作品总数': '0'});
    raw['videos_count'] = -1;
    expect(SupplementCatalog.actor(raw).actressInfo!.fields, isEmpty);
  });

  test('old blank actor snapshots do not mask newly mapped fields; new snapshot is reused', () async {
    final dir = await Directory.systemTemp.createTemp('jnext-db-actor-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = DiskCache(() async => dir);
    final site = ActorProfileSite();
    final f = await supplement(fixture: site);
    final old = SupplementCatalog.actor({
      'id': 'person',
      'name': '虚构演员',
    }, zone: 0);
    await cache.writeJson(
      'v1/supplement/${f.session.owner}/detail/${old.id}',
      CacheSnapshots.item(old),
    );
    final repo = SupplementCatalog(
      OrdinaryCatalog(),
      f.session,
      MemoryStore(),
      cache: cache,
    );
    addTearDown(repo.dispose);
    final item = (await repo.load(old.id))!;
    expect(item.actressInfo!.fields['生日'], '2000-01-02');
    final calls = f.site.adapter.calls.length;
    expect(
      (await repo.load(old.id))!.actressInfo!.fields,
      item.actressInfo!.fields,
    );
    expect(f.site.adapter.calls.length, calls);
    expect(
      site.adapter.calls
          .where((r) => r.uri.path == '/api/v1/actors/person')
          .length,
      1,
    );
  });

  test('failed works preserve available profile and offer retry without station writes', () async {
    final site = ActorProfileSite()..failWorks = true;
    final f = await supplement(fixture: site);
    final repo = SupplementCatalog(OrdinaryCatalog(), f.session, MemoryStore());
    addTearDown(repo.dispose);
    final item = (await repo.load('javdb:actress:person:0'))!;
    expect(item.actressInfo!.fields['生日'], '2000-01-02');
    expect(item.actressInfo!.firstWorks, isNull);
    expect(item.actressInfo!.worksError, isA<CatalogNetworkFailure>());
    expect(site.adapter.calls.where((r) => r.method != 'GET'), isEmpty);
  });

  for (final size in [
    const Size(360, 800),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'DB fields use shared actor profile, scroll and rotate at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final f = (await tester.runAsync(
          () => supplement(fixture: ActorProfileSite()),
        ))!;
        final store = MemoryStore();
        final repo = SupplementCatalog(OrdinaryCatalog(), f.session, store);
        addTearDown(repo.dispose);
        await mount(
          tester,
          session: f.session,
          catalog: repo,
          prefs: prefs,
          store: store,
          location: '/item/javdb:actress:person:0',
        );
        expect(find.byType(ActressDetail), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('actor-portrait'))),
          const Size(80, 80),
        );
        final toggle = find.byKey(const ValueKey('actor-fields-toggle'));
        if (size.shortestSide < 600) {
          expect(find.text('Instagram'), findsNothing);
          expect(toggle, findsOneWidget);
          await tester.ensureVisible(toggle);
          await tester.tap(toggle);
          await settle(tester);
        } else {
          expect(toggle, findsNothing);
        }
        for (final field in [
          '别名',
          '生日',
          '血型',
          '出生地',
          '身高',
          '罩杯',
          '胸围',
          '腰围',
          '臀围',
          'Twitter',
          'Instagram',
          '作品总数',
        ]) {
          expect(find.text(field), findsOneWidget);
        }
        expectDetailBaseline(tester, '年龄', '26');
        if (size.shortestSide < 600) {
          double left(String field) => tester.getTopLeft(find.text(field)).dx;
          expect(left('生日'), closeTo(left('胸围'), .01));
          expect(left('身高'), closeTo(left('腰围'), .01));
          expect(left('罩杯'), closeTo(left('臀围'), .01));
          expect(left('123'), closeTo(left('腰围'), .01));
          expectDetailBaseline(tester, '作品总数', '123');
          expectDetailBaseline(
            tester,
            'Instagram',
            'fictional_long_public_handle_for_layout',
          );
          await tester.ensureVisible(toggle);
          await tester.tap(toggle);
          await settle(tester);
          expect(find.text('作品总数'), findsNothing);
          await tester.tap(toggle);
          await settle(tester);
        }
        expect(find.text('165cm'), findsOneWidget);
        expect(find.byTooltip('收藏'), findsOneWidget);
        expect(find.text('Fictional internal share metadata'), findsNothing);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ActressDetail)),
        );
        for (final theme in [ThemeMode.dark, ThemeMode.light]) {
          await container.read(themeProvider.notifier).select(theme);
          await settle(tester);
          expect(tester.takeException(), isNull);
        }
        final reads = f.site.adapter.calls
            .where((r) => r.uri.path == '/api/v1/actors/person')
            .length;
        tester.view.physicalSize = Size(size.height, size.width);
        await settle(tester);
        expect(
          f.site.adapter.calls
              .where((r) => r.uri.path == '/api/v1/actors/person')
              .length,
          reads,
        );
        if (size.shortestSide >= 600) expect(toggle, findsNothing);
        expect(find.text('Instagram'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
