import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/state/app_state.dart';
import 'package:jnext/shared/widgets/catalog_image.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';

import 'image_decode_test.dart' show png;
import 'support.dart';

Widget themed(Widget child) => MaterialApp(
  theme: AppTheme.material(AppTheme.light),
  home: FTheme(
    data: AppTheme.light,
    child: Scaffold(body: child),
  ),
);

void main() {
  for (final dimensions in [const Size(800, 400), const Size(300, 500)]) {
    testWidgets(
      'cover fits its actual ratio $dimensions and opens the original',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final bytes = (await tester.runAsync(
          () => png(dimensions.width.toInt(), dimensions.height.toInt()),
        ))!;
        const item = CatalogItem(
          id: 'javbus:movie:DEMO-001',
          kind: ContentKind.movie,
          title: '虚构封面',
          subtitle: '',
          body: '',
          pageUrl: 'https://www.javbus.com/DEMO-001',
          coverUrl: 'https://images.example.test/poster.jpg',
          movieInfo: MovieInfo(
            fullCoverUrl: 'https://images.example.test/original.jpg',
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              catalogProvider.overrideWithValue(TestCatalogRepository()),
              catalogMediaLoaderProvider.overrideWithValue(
                (_, _, _) async => bytes,
              ),
            ],
            child: themed(const MovieDetail(item: item)),
          ),
        );
        await tester.runAsync(() async {
          final container = ProviderScope.containerOf(
            tester.element(find.byType(MovieDetail)),
          );
          await container.read(
            catalogImageSizeProvider((
              url: item.movieInfo!.fullCoverUrl!,
              referer: item.pageUrl!,
            )).future,
          );
        });
        await tester.pumpAndSettle();
        final cover = find.byType(CatalogImage).first;
        final rect = tester.getRect(cover);
        expect(
          rect.width / rect.height,
          closeTo(dimensions.width / dimensions.height, .001),
        );
        expect(
          tester.widget<CatalogImage>(cover).url,
          item.movieInfo!.fullCoverUrl,
        );
        await tester.tap(find.bySemanticsLabel('查看封面大图'));
        await tester.pumpAndSettle();
        expect(find.text('封面'), findsOneWidget);
        expect(
          tester.widget<CatalogImage>(find.byType(CatalogImage).last).url,
          item.movieInfo!.fullCoverUrl,
        );
        final cache = PaintingBinding.instance.imageCache;
        Future<Object> viewerKey() async {
          final viewer = find.descendant(
            of: find.byType(CatalogImage).last,
            matching: find.byType(Image),
          );
          final provider = tester.widget<Image>(viewer).image;
          final key = await provider.obtainKey(ImageConfiguration.empty);
          for (var i = 0; i < 100 && cache.statusForKey(key).pending; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
          }
          expect(cache.statusForKey(key).keepAlive, isTrue);
          return key;
        }

        final portrait = await viewerKey();
        tester.view.physicalSize = const Size(844, 390);
        await tester.pumpAndSettle();
        final landscape = await viewerKey();
        expect(landscape, isNot(portrait));
        expect(cache.statusForKey(portrait).untracked, isTrue);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(cache.statusForKey(landscape).untracked, isTrue);
        expect(find.bySemanticsLabel('查看封面大图'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'failed original visibly falls back to thumbnail and can retry the original',
    (tester) async {
      final bytes = (await tester.runAsync(() => png(120, 90)))!;
      var fail = true;
      final requests = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogMediaLoaderProvider.overrideWithValue((uri, _, _) async {
              requests.add(uri.path);
              if (uri.path == '/full.jpg' && fail) {
                throw const CatalogFailure('原图不可用');
              }
              return bytes;
            }),
          ],
          child: themed(
            const SizedBox(
              width: 300,
              height: 200,
              child: CatalogImage(
                url: 'https://images.example.test/full.jpg',
                fallbackUrl: 'https://images.example.test/thumb.jpg',
                referer: 'https://www.javbus.com/DEMO-001',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('原图不可用 · 仅缩略图'), findsOneWidget);
      expect(requests, containsAllInOrder(['/full.jpg', '/thumb.jpg']));
      fail = false;
      await tester.tap(find.bySemanticsLabel('原图不可用，点击重新加载原图'));
      await tester.pumpAndSettle();
      expect(find.text('原图不可用 · 仅缩略图'), findsNothing);
      expect(requests.last, '/full.jpg');
      expect(tester.takeException(), isNull);
    },
  );
}
