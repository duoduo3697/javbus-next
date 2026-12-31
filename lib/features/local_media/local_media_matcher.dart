import '../../shared/data/catalog.dart';
import '../../shared/data/cache_snapshots.dart';
import '../../shared/data/movie_identity.dart';
import '../search/movie_search_controller.dart';
import 'local_media_repository.dart';

/// Runs only after an explicit scan; incomplete or ambiguous lanes never bind.
Future<void> matchLocalVideos({
  required LocalMediaRepository media,
  required CatalogRepository catalog,
  required String owner,
  required bool Function() isCurrent,
  bool includeSupplement = false,
  Stopwatch? stopwatch,
}) async {
  final checked = <String, CatalogItem?>{}, restored = <String>{};
  var failed = false;
  final pending = Map<LocalVideo, CatalogItem>.identity();
  final elapsed = (stopwatch ?? Stopwatch())..start();
  Future<void> flush() async {
    if (pending.isEmpty) return;
    await media.applyMatches(owner, pending, isCurrent: isCurrent);
    pending.clear();
    elapsed.reset();
  }

  final legacy = <String>{
    if (includeSupplement)
      for (final video in media.videos)
        if (video.bindings[owner] case final String id)
          if (id.startsWith('javdb:movie:') &&
              media.matches[owner]?[id]?.movieSource == null)
            id,
  };
  final summaries = <String, CatalogItem>{};
  if (legacy.isNotEmpty && isCurrent()) {
    try {
      for (final item in await catalog.summaries(legacy)) {
        summaries[item.id] = item;
      }
    } on CatalogFailure {
      failed = true;
    }
  }

  // Each checkpoint serializes the full library. Aim for eight writes on
  // fast scans, still limiting unsaved changes and slow network work.
  final checkpointSize = ((media.videos.length + 7) ~/ 8).clamp(64, 512);
  // Photos share the same record. Avoid rewriting a large mixed library on
  // every slow lookup. Check at file boundaries and always flush at the end.
  final librarySize = media.videos.length + media.images.length;
  final checkpointSeconds = ((librarySize + 255) ~/ 256).clamp(2, 10);
  for (final video in media.videos) {
    if (pending.isNotEmpty &&
        (pending.length >= checkpointSize ||
            elapsed.elapsed.inSeconds >= checkpointSeconds)) {
      await flush();
    }
    if (!isCurrent()) return;
    final binding = video.bindings[owner];
    if (binding != null) {
      if (includeSupplement &&
          binding.startsWith('javdb:movie:') &&
          media.matches[owner]?[binding]?.movieSource == null &&
          restored.add(binding)) {
        try {
          var item = summaries[binding];
          if (item == null || localMovieSource(item) == null) {
            item = catalog is CatalogSnapshots
                ? await (catalog as CatalogSnapshots).refreshDetail(binding)
                : await catalog.load(binding);
          }
          if (!isCurrent()) return;
          if (item != null &&
              item.id == binding &&
              localMovieSource(item) != null) {
            pending[video] = item;
          }
        } on CatalogFailure {
          failed = true;
        }
      }
      continue;
    }
    if (!video.available) continue;
    final codes = video.codes;
    if (codes.length != 1) continue;
    final code = codes.single;
    if (!checked.containsKey(code)) {
      checked[code] = null;
      try {
        final queries = movieSearchQueries(
          code,
          includeSupplement && normalizeMovieCode(code).startsWith('FC2-')
              ? MovieSearchType.fc2
              : MovieSearchType.all,
          MovieRange.all,
          includeBus: owner.startsWith('javbus:'),
          includeSupplement: includeSupplement,
        );
        final pages = await Future.wait([
          for (final q in queries) catalog.fetch(q, 0),
        ]);
        if (!isCurrent()) return;
        if (pages.any((p) => p.nextPage != null || p.nextUrl != null)) continue;
        final matches = <String, Map<String, CatalogItem>>{};
        for (final item in pages.expand((p) => p.items)) {
          if (isRemovedOnlineContent(item) ||
              item.kind != ContentKind.movie ||
              (!item.isRemoteMovie && !item.id.startsWith('javdb:movie:'))) {
            continue;
          }
          if (normalizeMovieCode(catalogMovieCode(item) ?? '') !=
              normalizeMovieCode(code)) {
            continue;
          }
          if (localMovieSource(item) == null) {
            // An exact code without a known category still needs manual review.
            matches.putIfAbsent(item.id, () => {})[item.id] = item;
            continue;
          }
          matches.putIfAbsent(
            movieSearchIdentity(item, code: catalogMovieCode(item)),
            () => {},
          )[item.id] = item;
        }
        if (matches.length == 1) {
          final records = matches.values.single.values.toList();
          final bus = records.where((i) => i.isRemoteMovie).length;
          if (bus <= 1 &&
              records.length - bus <= 1 &&
              records.every((i) => localMovieSource(i) != null)) {
            checked[code] = MovieSearchMatch(records.first, records).preferred;
          }
        }
      } on CatalogFailure {
        failed = true;
      }
    }
    if (checked[code] case final CatalogItem item?) {
      if (!isCurrent()) return;
      pending[video] = item;
    }
  }
  await flush();
  if (failed) throw const CatalogFailure('部分影片匹配未完成，请重试或手动确认');
}
