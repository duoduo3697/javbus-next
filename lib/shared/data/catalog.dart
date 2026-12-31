import 'forum_models.dart';

enum ContentKind { movie, actress, post }

enum MovieRange {
  all('全部影片'),
  magnet('已有磁力');

  const MovieRange(this.label);
  final String label;
  static const busDefault = magnet;
}

// anime is decode-only compatibility for existing records.
enum MovieSource { regular, fc2, anime }

bool isRemovedOnlineContent(CatalogItem item) =>
    item.movieSource == MovieSource.anime || isRemovedOnlineScope(item.id);

bool isRemovedOnlineScope(String value) =>
    RegExp(r'^javdb:(?:actress|genre|maker|series|director):[^:]+:4$')
        .hasMatch(value);

bool isSupplementCatalogId(String id) =>
    id.startsWith('javdb:movie:') || id.startsWith('javdb:actress:');

bool isRemoteCatalogId(String id) =>
    id.startsWith('javbus:movie:') || id.startsWith('javbus:actress:');

bool isRemoteContentId(String id) =>
    isRemoteCatalogId(id) ||
    isSupplementCatalogId(id) ||
    id.startsWith('javbus:post:');

class CatalogGenre {
  const CatalogGenre({
    required this.id,
    required this.name,
    this.group,
    this.count,
  });
  final String id, name;
  final String? group;
  final int? count;
}

class CatalogVendor {
  const CatalogVendor({required this.id, required this.name});
  final String id, name;
}

class CatalogItem {
  const CatalogItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.body,
    this.tags = const [],
    this.authorId,
    this.board,
    this.category,
    this.pinned = false,
    this.pageUrl,
    this.coverUrl,
    this.movieInfo,
    this.actressInfo,
    this.favoritePageUrl,
    this.images = const [],
    this.authorAvatarUrl,
    this.collectedAt,
    this.releaseDate,
    this.movieCode,
    this.movieSource,
    this.resourceTags = const [],
  });
  final String id;
  final ContentKind kind;
  final String title;
  final String subtitle;
  final String body;
  final List<String> tags;
  final String? authorId;
  final ForumBoard? board;
  final String? category;
  final bool pinned;
  final String? pageUrl;
  final String? coverUrl;
  final MovieInfo? movieInfo;
  final ActressInfo? actressInfo;
  final String? favoritePageUrl;
  final List<ForumImage> images;
  final String? authorAvatarUrl;
  final String? collectedAt;
  final String? releaseDate, movieCode;
  final MovieSource? movieSource;
  MovieSource get resolvedMovieSource =>
      movieSource ??
      (RegExp(
            r'^FC2[-_\s]*(?:PPV[-_\s]*)?\d',
            caseSensitive: false,
          ).hasMatch(movieCode ?? '')
          ? MovieSource.fc2
          : MovieSource.regular);
  final List<String> resourceTags;
  String get displayTitle => kind == ContentKind.actress
      ? title.replaceFirst(RegExp(r'\s*[（(]?[有無无][碼码][）)]?\s*$'), '').trim()
      : title;
  bool get isRemoteMovie => id.startsWith('javbus:movie:');
  bool get isRemoteActress => id.startsWith('javbus:actress:');
  bool get isRemotePost => id.startsWith('javbus:post:');
  bool get isRemote => isRemoteContentId(id);
}

extension PostSummary on CatalogItem {
  bool get needsPostSummary =>
      isRemotePost &&
      (authorId == null ||
          authorAvatarUrl == null ||
          postViews == null ||
          subtitle == board?.label);

  String? get postViews => tags
      .where((tag) => tag.startsWith('浏览 ') && tag.length > 3)
      .firstOrNull
      ?.substring(3);

  // List, search and individual thread pages expose different subsets of the
  // same public fields. Never substitute another author's identity or a reply.
  CatalogItem withPostFallback(CatalogItem? previous) {
    if (!isRemotePost || previous == null || previous.id != id) return this;
    final sameAuthor =
        authorId == null ||
        previous.authorId == null ||
        authorId == previous.authorId;
    final avatar =
        authorAvatarUrl ?? (sameAuthor ? previous.authorAvatarUrl : null);
    final uid = authorId ?? (sameAuthor ? previous.authorId : null);
    final views = postViews == null ? previous.postViews : null;
    final byline =
        sameAuthor &&
            (subtitle.isEmpty || subtitle == board?.label) &&
            previous.board == board &&
            previous.subtitle.isNotEmpty
        ? previous.subtitle
        : subtitle;
    if (avatar == authorAvatarUrl &&
        uid == authorId &&
        views == null &&
        byline == subtitle) {
      return this;
    }
    return CatalogItem(
      id: id,
      kind: kind,
      title: title,
      subtitle: byline,
      body: body,
      tags: views == null ? tags : [...tags, '浏览 $views'],
      authorId: uid,
      authorAvatarUrl: avatar,
      board: board,
      category: category,
      pinned: pinned,
      pageUrl: pageUrl,
      images: images,
      collectedAt: collectedAt,
    );
  }
}

class MovieImage {
  const MovieImage(this.thumbnail, this.fullSize);
  final String thumbnail, fullSize;
}

class MovieInfo {
  const MovieInfo({
    this.fullCoverUrl,
    this.fields = const {},
    this.performers = const [],
    this.images = const [],
    this.actresses = const [],
    this.genres = const [],
    this.vendors = const {},
    this.resourcesUri,
    this.siteFavorites = const {},
    this.favoriteOwner,
    this.favoriteRevision = 0,
    this.relatedMovies,
  });
  final String? fullCoverUrl;
  final Map<String, String> fields;
  final List<String> performers;
  final List<MovieImage> images;
  final List<CatalogItem> actresses;
  final List<CatalogGenre> genres;
  final Map<String, CatalogVendor> vendors;
  final Uri? resourcesUri;
  final Map<String, bool> siteFavorites;
  final String? favoriteOwner;
  final int favoriteRevision;
  // Null distinguishes an older snapshot from a checked, empty recommendation list.
  final List<CatalogItem>? relatedMovies;
}

class MovieResource {
  const MovieResource({
    required this.name,
    required this.magnet,
    this.size,
    this.date,
    this.tags = const [],
  });
  final String name, magnet;
  final String? size, date;
  final List<String> tags;
}

class ActorWorkOptions {
  const ActorWorkOptions({this.flags = const {}, this.genres = const []});
  final Map<String, String> flags;
  final List<CatalogGenre> genres;
}

class ActressInfo {
  const ActressInfo({
    this.fields = const {},
    this.firstWorks,
    this.worksError,
    this.worksRange = MovieRange.all,
    this.workOptions,
  });
  final Map<String, String> fields;
  final ContentPage? firstWorks;
  final CatalogFailure? worksError;
  final MovieRange worksRange;
  final ActorWorkOptions? workOptions;
}

enum CatalogFailureKind {
  unknown,
  connection,
  timeout,
  login,
  verification,
  rateLimited,
  malformed,
  denied,
  unavailable,
}

class CatalogFailure implements Exception {
  const CatalogFailure(this.message, {this.kind = CatalogFailureKind.unknown});
  final String message;
  final CatalogFailureKind kind;
  @override
  String toString() => message;
}

/// A confirmed denial must never be replaced with a previously visible page.
class CatalogAccessFailure extends CatalogFailure {
  const CatalogAccessFailure(
    super.message, {
    super.kind = CatalogFailureKind.denied,
  });
}

class CatalogNetworkFailure extends CatalogFailure {
  const CatalogNetworkFailure(
    super.message, {
    super.kind = CatalogFailureKind.connection,
  });
}

class FeedQuery {
  const FeedQuery(
    this.kind, {
    this.keyword = '',
    this.filter,
    this.board,
    this.order = ForumOrder.published,
    this.pinnedOnly = false,
    this.movieRange = MovieRange.all,
    this.movieSource = MovieSource.regular,
    this.activity = ForumActivity.all,
    this.digestOnly = false,
    this.pollsOnly = false,
  });
  final ContentKind kind;
  final String keyword;
  final String? filter;
  final ForumBoard? board;
  final ForumOrder order;
  final bool pinnedOnly;
  final MovieRange movieRange;
  final MovieSource movieSource;
  final ForumActivity activity;
  final bool digestOnly, pollsOnly;
}

class ContentPage {
  const ContentPage(this.items, this.nextPage, {this.nextUrl});
  final List<CatalogItem> items;
  final int? nextPage;
  final Uri? nextUrl;
}

/// Owned by one open history tab. A hit still requires a fresh storage read,
/// an exact match of the saved JSON and the same repository session.
class SavedSummaryCache {
  final _entries = <String, ({Object session, String raw, CatalogItem item})>{};

  CatalogItem? lookup(String id, Object session, String raw) {
    final entry = _entries[id];
    return entry != null && entry.session == session && entry.raw == raw
        ? entry.item
        : null;
  }

  void remember(CatalogItem item, Object session, String raw) {
    if (_entries.length < 500 || _entries.containsKey(item.id)) {
      _entries[item.id] = (session: session, raw: raw, item: item);
    }
  }

  void retain(bool Function(String) contains) {
    _entries.removeWhere((id, _) => !contains(id));
  }
}

abstract interface class CatalogRepository {
  Future<ContentPage> fetch(FeedQuery query, int page, {Uri? pageUrl});
  CatalogItem? find(String id);
  Future<CatalogItem?> load(String id);
  Future<CatalogItem?> summary(String id);
  Future<List<CatalogItem>> summaries(
    Iterable<String> ids, {
    SavedSummaryCache? decoded,
  });
  Future<List<CatalogGenre>> fetchGenres();
  Future<List<MovieResource>> fetchResources(CatalogItem movie);
}
