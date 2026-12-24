import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jnext/app/app.dart';
import 'package:jnext/features/forum/forum_read_repository.dart';
import 'package:jnext/features/forum/remote_post_reader.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';

import 'forum_reading_regression_test.dart' show ChangingSnapshot;
import 'support.dart';

void main() {
  testWidgets('immediate fresh response needs no unpainted preview frame', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repository = ChangingSnapshot();
    repository.pending.complete(repository.make(false));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          localStoreProvider.overrideWithValue(MemoryStore()),
          forumReadRepositoryProvider.overrideWithValue(repository),
          catalogProvider.overrideWithValue(TestCatalogRepository()),
        ],
        child: const JNextApp(initialLocation: '/post/javbus:post:101'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('缓存段落'), findsWidgets);
    expect(find.byKey(const ValueKey('reader-held-frame')), findsNothing);
    expect(
      tester
          .state<RemotePostReaderState>(find.byType(RemotePostReader))
          .restoring,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });
  for (final dark in [false, true]) {
    for (final result in ['same', 'changed', 'network failure', 'denied']) {
      testWidgets(
        'readable cached thread stays presented during $result dark=$dark',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(412, 892);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          SharedPreferences.setMockInitialValues({
            'theme': dark ? 'dark' : 'light',
          });
          final prefs = await SharedPreferences.getInstance();
          final repository = ChangingSnapshot();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                preferencesProvider.overrideWithValue(prefs),
                localStoreProvider.overrideWithValue(MemoryStore()),
                forumReadRepositoryProvider.overrideWithValue(repository),
                catalogProvider.overrideWithValue(TestCatalogRepository()),
              ],
              child: const JNextApp(initialLocation: '/post/javbus:post:101'),
            ),
          );
          final reader = find.byType(RemotePostReader);
          for (var i = 0; i < 100; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (reader.evaluate().isNotEmpty &&
                !tester.state<RemotePostReaderState>(reader).restoring) {
              break;
            }
          }
          await tester.pump(const Duration(milliseconds: 16));
          final state = tester.state<RemotePostReaderState>(reader);
          expect(find.textContaining('缓存段落'), findsWidgets);
          final before = state.scroll.offset;
          switch (result) {
            case 'same':
              repository.pending.complete(repository.make(true));
            case 'changed':
              repository.pending.complete(repository.make(false));
            case 'network failure':
              repository.pending.completeError(
                const CatalogNetworkFailure('网络暂不可用'),
              );
            case 'denied':
              repository.pending.completeError(
                const CatalogAccessFailure('无权读取'),
              );
          }
          for (var i = 0; i < 100; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (result == 'denied') {
              expect(find.textContaining('缓存段落'), findsNothing);
              expect(
                find.byKey(const ValueKey('reader-held-frame')),
                findsNothing,
              );
            } else {
              expect(
                find.byWidgetPredicate(
                  (w) =>
                      w is CircularProgressIndicator &&
                      w.semanticsLabel == '正在恢复阅读位置',
                ),
                findsNothing,
              );
              final held = find.byKey(const ValueKey('reader-held-frame'));
              if (held.evaluate().isNotEmpty) {
                expect(
                  tester.widget<RawImage>(held).image!.width,
                  greaterThan(0),
                );
                // Only the scrolling reader and reply bar are frozen. The
                // fixed toolbar must remain visible above the held frame.
                final screen = tester.getRect(reader);
                final toolbar = tester.getRect(find.byType(AppBar));
                expect(
                  tester.getRect(held),
                  Rect.fromLTRB(
                    screen.left,
                    toolbar.bottom,
                    screen.right,
                    screen.bottom,
                  ),
                );
              } else {
                expect(find.textContaining('缓存段落'), findsWidgets);
              }
            }
            if (!state.restoring && !state.reader.loading) break;
          }
          await tester.pump(const Duration(milliseconds: 16));
          expect(state.restoring, isFalse);
          expect(find.byKey(const ValueKey('reader-held-frame')), findsNothing);
          if (result == 'denied') {
            expect(state.reader.item, isNull);
          } else {
            expect(find.textContaining('缓存段落'), findsWidgets);
            expect(state.scroll.offset, closeTo(before, 1));
          }
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
