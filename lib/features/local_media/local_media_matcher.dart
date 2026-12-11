import '../../shared/data/catalog.dart';
import 'local_media_repository.dart';

/// Runs only after an explicit scan, against the currently verified account.
Future<void> matchLocalVideos({
  required LocalMediaRepository media,
  required CatalogRepository catalog,
  required String owner,
  required bool Function() isCurrent,
}) async {
  final checked = <String, String?>{};
  for (final video in [...media.videos]) {
    if (!isCurrent()) return;
    if (!video.available ||
        video.bindings[owner] != null ||
        video.codes.length != 1) {
      continue;
    }
    final code = video.codes.single;
    if (!checked.containsKey(code)) {
      final page = await catalog.fetch(
        FeedQuery(ContentKind.movie, keyword: code),
        0,
      );
      if (!isCurrent()) return;
      final exact = page.items
          .where((item) => item.isRemoteMovie && catalogMovieCode(item) == code)
          .map((item) => item.id)
          .toSet();
      // A partial page cannot prove uniqueness; leave it for manual selection.
      checked[code] =
          page.nextPage == null && page.nextUrl == null && exact.length == 1
          ? exact.single
          : null;
    }
    if (checked[code] case final String id) {
      if (!isCurrent()) return;
      await media.bind(video.id, owner, id, isCurrent: isCurrent);
    }
  }
}
