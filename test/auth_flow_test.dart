import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/auth/login_page.dart';
import 'package:jnext/features/library/javbus_repository.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'auth_test.dart' show FakeSite, MemorySession;
import 'support.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(1280, 800)]) {
    testWidgets(
      'native login preserves guest ownership and starts one favorite sync at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = size.width < 400
            ? 1.6
            : 1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        SharedPreferences.setMockInitialValues({'mainEntry': '/favorites'});
        final prefs = await SharedPreferences.getInstance();
        final site = FakeSite(), store = MemoryStore();
        final auth = AuthRepository(
          store: MemorySession(),
          client: site.transport(),
          loginClient: site.transport,
        );
        addTearDown(auth.dispose);
        await store.setFavorite(
          'javbus:movie:GUEST-001',
          true,
          owner: 'javbus:guest',
          summary: const CatalogItem(
            id: 'javbus:movie:GUEST-001',
            kind: ContentKind.movie,
            title: '访客测试收藏',
            subtitle: '本地',
            body: '',

            pageUrl: 'https://www.javbus.com/GUEST-001',
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              preferencesProvider.overrideWithValue(prefs),
              localStoreProvider.overrideWithValue(store),
              authRepositoryProvider.overrideWithValue(auth),
              catalogProvider.overrideWithValue(
                JavbusCatalogRepository(store, client: auth.client),
              ),
            ],
            child: const JNextApp(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('访客测试收藏'), findsOneWidget);
        await tester.tap(find.text('我的').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('account-area')));
        await tester.pumpAndSettle();
        expect(find.byType(SiteLoginPage), findsOneWidget);
        final fields = find.byType(TextFormField);
        for (final (index, text) in [
          (0, '虚构用户'),
          (1, 'fixture-password'),
          (2, 'DEMO'),
        ]) {
          await tester.ensureVisible(fields.at(index));
          await tester.enterText(fields.at(index), text);
        }
        await tester.ensureVisible(find.byType(FilledButton));
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(auth.verified, isTrue);
        expect(find.byType(SiteLoginPage), findsNothing);
        expect(find.text('访客测试收藏'), findsNothing);
        expect(
          site.calls.where((r) => r.uri.path.startsWith('/member/')),
          isNotEmpty,
        );
        expect(site.calls.where((r) => r.method == 'POST'), hasLength(1));
        await tester.tap(find.byTooltip('账号与设置'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('退出登录'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(find.text('退出登录'));
        await tester.pumpAndSettle();
        expect(find.text('退出当前账号？'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('退出登录'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('收藏'));
        await tester.pumpAndSettle();
        expect(find.text('访客测试收藏'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
