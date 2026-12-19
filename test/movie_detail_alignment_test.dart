import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/features/library/movie_detail.dart';
import 'package:jnext/shared/data/catalog.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';

import 'movie_detail_layout_test.dart'
    show MovieLayoutRepository, movieLayoutFixture, mountMovie;

class AlignedRepository extends MovieLayoutRepository {
  @override
  CatalogItem? find(String id) {
    final base = movieLayoutFixture();
    return CatalogItem(
      id: base.id,
      kind: base.kind,
      title: base.title,
      subtitle: base.subtitle,
      tags: const ['虚构类型'],
      body: '',
      pageUrl: base.pageUrl,
      coverUrl: base.coverUrl,
      movieInfo: MovieInfo(
        fields: base.movieInfo!.fields,
        actresses: base.movieInfo!.actresses,
        images: base.movieInfo!.images,
        genres: const [CatalogGenre(id: 'javbus:genre:demo', name: '虚构类型')],
        relatedMovies: [
          for (var i = 0; i < 15; i++)
            CatalogItem(
              id: 'javbus:movie:DEMO-${100 + i}',
              kind: ContentKind.movie,
              title: '虚构推荐$i',
              subtitle: '',
              body: '',
              movieCode: 'DEMO-${100 + i}',
              coverUrl: 'https://images.example.test/related$i.jpg',
            ),
        ],
      ),
    );
  }
}

void main() {
  for (final window in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'detail headings align with global three-size cards $window dark=$dark',
        (tester) async {
          tester.platformDispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final repo = AlignedRepository();
          await mountMovie(tester, repo, window, 1.3, []);
          final scrollable = find
              .descendant(
                of: find.byType(MovieDetail),
                matching: find.byType(Scrollable),
              )
              .last;
          await tester.ensureVisible(find.text('演员'));
          await tester.pumpAndSettle();
          final actorX = tester.getTopLeft(find.text('演员')).dx;
          expect(tester.getTopLeft(find.text('类型')).dx, closeTo(actorX, .1));
          await tester.scrollUntilVisible(
            find.text('预览图'),
            200,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          final previewX = tester.getTopLeft(find.text('预览图')).dx;
          if (!AppLayout.useSplit(
            tester.element(find.byType(MovieDetail)),
            window.width,
          )) {
            expect(previewX, closeTo(actorX, .1));
          }
          await tester.scrollUntilVisible(
            find.text('资源'),
            200,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(find.text('资源')).dx, closeTo(previewX, .1));
          await tester.scrollUntilVisible(
            find.text('相关影片'),
            200,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          final container = ProviderScope.containerOf(
            tester.element(find.byType(ItemGrid)),
          );
          for (final size in MovieCardSize.values) {
            await container.read(movieCardSizeProvider.notifier).select(size);
            await tester.pumpAndSettle();
            if (find.text('相关影片').evaluate().isEmpty) {
              await tester.scrollUntilVisible(
                find.text('相关影片'),
                -150,
                scrollable: scrollable,
              );
            }
            final headingX = tester.getTopLeft(find.text('相关影片')).dx;
            await tester.ensureVisible(find.text('虚构推荐0'));
            await tester.pumpAndSettle();
            final card = tester.getRect(find.byType(MovieCard).first);
            final viewport = tester.getRect(scrollable);
            expect(card.left, closeTo(previewX, .1));
            expect(headingX, closeTo(card.left, .1));
            final target =
                switch (size) {
                  MovieCardSize.small => 140.0,
                  MovieCardSize.medium => 180.0,
                  MovieCardSize.large => 240.0,
                } *
                1.3;
            if (window.shortestSide >= 600) {
              expect(card.width, closeTo(target, .1));
            }
            expect(card.right, lessThanOrEqualTo(viewport.right - 16 + .1));
            expect(tester.takeException(), isNull);
          }
          expect(repo.resourceReads, 1);
          await tester.pump(const Duration(seconds: 3));
        },
      );
    }
  }
}
