import '../../features/forum/forum_read_repository.dart';
import 'catalog.dart';
import 'forum_models.dart';

/// Parsed display data only: no HTML, cookies, write tokens or permissions.
class CacheSnapshots {
  static Map<String, Object?> item(CatalogItem value) => {
    'id': value.id, 'kind': value.kind.name, 'title': value.title,
    'subtitle': value.subtitle, 'body': value.body, 'tags': value.tags,
    'authorId': value.authorId, 'board': value.board?.name,
    'category': value.category, 'pinned': value.pinned,
    'page': value.pageUrl, 'cover': value.coverUrl,
    'favoritePage': value.favoritePageUrl,
    'images': value.images.map(image).toList(),
    'avatar': value.authorAvatarUrl, 'release': value.releaseDate,
    'code': value.movieCode, 'resourceTags': value.resourceTags,
    'movieSource': value.movieSource?.name,
    if (value.movieInfo case final info?)
      'movie': {
        'cover': info.fullCoverUrl,
        'fields': info.fields,
        'performers': info.performers,
        'images': [
          for (final i in info.images) [i.thumbnail, i.fullSize],
        ],
        'actresses': info.actresses.map(item).toList(),
        if (info.relatedMovies case final related?)
          'related': related.map(item).toList(),
        'genres': info.genres.map(genre).toList(),
        'vendors': info.vendors.map((key, v) => MapEntry(key, [v.id, v.name])),
      },
    // Works are dynamic and loaded through their own paginated feed.
    if (value.actressInfo case final info?)
      'actress': {
        'fields': info.fields,
        if (info.workOptions case final options?)
          'workOptions': {
            'flags': options.flags,
            'genres': options.genres.map(genre).toList(),
          },
      },
  };

  static CatalogItem decodeItem(Map<String, dynamic> j) {
    final movie = j['movie'] as Map<String, dynamic>?;
    final actress = j['actress'] as Map<String, dynamic>?;
    return CatalogItem(
      id: j['id'] as String,
      kind: ContentKind.values.byName(j['kind'] as String),
      title: j['title'] as String,
      subtitle: j['subtitle'] as String,
      body: j['body'] as String,
      tags: List<String>.from(j['tags'] as List),
      authorId: j['authorId'] as String?,
      board: j['board'] == null
          ? null
          : ForumBoard.values.byName(j['board'] as String),
      category: j['category'] as String?,
      pinned: j['pinned'] as bool,
      pageUrl: j['page'] as String?,
      coverUrl: j['cover'] as String?,
      favoritePageUrl: j['favoritePage'] as String?,
      images: [
        for (final i in j['images'] as List)
          decodeImage(i as Map<String, dynamic>),
      ],
      authorAvatarUrl: j['avatar'] as String?,
      releaseDate: j['release'] as String?,
      movieCode: j['code'] as String?,
      movieSource: MovieSource.values
          .where((value) => value.name == j['movieSource'])
          .firstOrNull,
      resourceTags: List<String>.from(j['resourceTags'] as List),
      movieInfo: movie == null
          ? null
          : MovieInfo(
              fullCoverUrl: movie['cover'] as String?,
              fields: Map<String, String>.from(movie['fields'] as Map),
              performers: List<String>.from(movie['performers'] as List),
              images: [
                for (final i in movie['images'] as List)
                  MovieImage(i[0] as String, i[1] as String),
              ],
              actresses: [
                for (final a in movie['actresses'] as List)
                  decodeItem(a as Map<String, dynamic>),
              ],
              relatedMovies: movie['related'] == null
                  ? null
                  : [
                      for (final related in movie['related'] as List)
                        decodeItem(related as Map<String, dynamic>),
                    ],
              genres: [
                for (final g in movie['genres'] as List)
                  decodeGenre(g as Map<String, dynamic>),
              ],
              vendors: (movie['vendors'] as Map<String, dynamic>).map(
                (key, v) => MapEntry(
                  key,
                  CatalogVendor(id: v[0] as String, name: v[1] as String),
                ),
              ),
            ),
      actressInfo: actress == null
          ? null
          : ActressInfo(
              fields: Map<String, String>.from(actress['fields'] as Map),
              workOptions: actress['workOptions'] is Map
                  ? ActorWorkOptions(
                      flags: Map<String, String>.from(
                        actress['workOptions']['flags'] as Map,
                      ),
                      genres: [
                        for (final g
                            in actress['workOptions']['genres'] as List)
                          decodeGenre(Map<String, dynamic>.from(g as Map)),
                      ],
                    )
                  : null,
            ),
    );
  }

  static Map<String, Object?> genre(CatalogGenre g) => {
    'id': g.id,
    'name': g.name,
    'group': g.group,
    if (g.count != null) 'count': g.count,
  };
  static CatalogGenre decodeGenre(Map<String, dynamic> j) => CatalogGenre(
    id: j['id'] as String,
    name: j['name'] as String,
    group: j['group'] as String?,
    count: j['count'] as int?,
  );
  static Map<String, Object?> page(ContentPage p) => {
    'items': p.items.map(item).toList(),
    'next': p.nextPage,
    'url': p.nextUrl?.toString(),
  };
  static ContentPage decodePage(Map<String, dynamic> j) => ContentPage(
    [for (final i in j['items'] as List) decodeItem(i as Map<String, dynamic>)],
    j['next'] as int?,
    nextUrl: uri(j['url']),
  );
  static Uri? uri(Object? value) =>
      value == null ? null : Uri.parse(value as String);

  static Map<String, Object?> image(ForumImage i) => {
    'url': i.url,
    'thumb': i.thumbnail,
    'ratio': i.aspectRatio,
    'width': i.width,
    'height': i.height,
  };
  static ForumImage decodeImage(Map<String, dynamic> j) => ForumImage(
    j['url'] as String,
    thumbnail: j['thumb'] as String?,
    aspectRatio: (j['ratio'] as num).toDouble(),
    width: (j['width'] as num?)?.toDouble(),
    height: (j['height'] as num?)?.toDouble(),
  );
  static Map<String, Object?> block(ForumBlock b) => {
    'spans': [
      for (final s in b.spans)
        {
          'text': s.text,
          'link': s.link?.toString(),
          'magnet': s.magnet,
          'bold': s.bold,
        },
    ],
    'image': b.image == null ? null : image(b.image!),
    'quoted': b.quoted,
    'quoteId': b.quoteId,
    'sourceIndex': b.sourceIndex,
    'sourceSpan': b.sourceSpan,
    'imageLink': b.imageLink?.toString(),
    if (b.table case final table?)
      'table': [
        for (final row in table.rows)
          [
            for (final cell in row)
              {
                'blocks': cell.blocks.map(block).toList(),
                'columns': cell.columns,
                'rows': cell.rows,
              },
          ],
      ],
  };
  static ForumBlock decodeBlock(Map<String, dynamic> j) => ForumBlock(
    spans: [
      for (final s in j['spans'] as List)
        ForumInline(
          s['text'] as String,
          link: uri(s['link']),
          magnet: s['magnet'] as String?,
          bold: s['bold'] as bool,
        ),
    ],
    image: j['image'] == null
        ? null
        : decodeImage(j['image'] as Map<String, dynamic>),
    quoted: j['quoted'] as bool,
    quoteId: j['quoteId'] as int?,
    sourceIndex: j['sourceIndex'] as int?,
    sourceSpan: j['sourceSpan'] as int? ?? 1,
    imageLink: uri(j['imageLink']),
    table: j['table'] == null
        ? null
        : ForumTable([
            for (final row in j['table'] as List)
              [
                for (final cell in row as List)
                  ForumTableCell(
                    [
                      for (final b in cell['blocks'] as List)
                        decodeBlock(b as Map<String, dynamic>),
                    ],
                    columns: cell['columns'] as int,
                    rows: cell['rows'] as int,
                  ),
              ],
          ]),
  );
  static Map<String, Object?> comment(ForumComment c) => {
    'id': c.id,
    'author': c.author,
    'body': c.body,
    'replyTo': c.replyTo,
    'time': c.time,
    'content': c.content.map(block).toList(),
    'avatar': c.avatarUrl,
    'authorId': c.authorId,
  };
  static ForumComment decodeComment(Map<String, dynamic> j) => ForumComment(
    id: j['id'] as String,
    author: j['author'] as String,
    body: j['body'] as String,
    replyTo: j['replyTo'] as String?,
    time: j['time'] as String?,
    content: [
      for (final b in j['content'] as List)
        decodeBlock(b as Map<String, dynamic>),
    ],
    avatarUrl: j['avatar'] as String?,
    authorId: j['authorId'] as String?,
  );
  static Map<String, Object?> reply(ForumReply r) => {
    'id': r.id,
    'author': r.author,
    'body': r.body,
    'floor': r.floor,
    'comments': r.comments.map(comment).toList(),
    'time': r.time,
    'content': r.content.map(block).toList(),
    'signature': r.signature.map(block).toList(),
    'page': r.pageUri?.toString(),
    'next': r.commentNext?.toString(),
    'total': r.commentTotal,
    'avatar': r.avatarUrl,
    'authorId': r.authorId,
  };
  static ForumReply decodeReply(Map<String, dynamic> j) => ForumReply(
    id: j['id'] as String,
    author: j['author'] as String,
    body: j['body'] as String,
    floor: j['floor'] as int?,
    comments: [
      for (final c in j['comments'] as List)
        decodeComment(c as Map<String, dynamic>),
    ],
    time: j['time'] as String?,
    content: [
      for (final b in j['content'] as List)
        decodeBlock(b as Map<String, dynamic>),
    ],
    signature: [
      for (final b in j['signature'] as List)
        decodeBlock(b as Map<String, dynamic>),
    ],
    pageUri: uri(j['page']),
    commentNext: uri(j['next']),
    commentTotal: j['total'] as int?,
    avatarUrl: j['avatar'] as String?,
    authorId: j['authorId'] as String?,
  );
  static Map<String, Object?> thread(ForumThreadPage p) => {
    'item': item(p.item), 'floors': p.floors.map(reply).toList(),
    'uri': p.uri.toString(),
    'next': p.next?.toString(),
    'authorOnly': p.authorOnly?.toString(),
    // A cached HTTP clock is not a current server-time observation.
  };
  static ForumThreadPage decodeThread(Map<String, dynamic> j) =>
      ForumThreadPage(
        decodeItem(j['item'] as Map<String, dynamic>),
        [
          for (final r in j['floors'] as List)
            decodeReply(r as Map<String, dynamic>),
        ],
        uri: Uri.parse(j['uri'] as String),
        next: uri(j['next']),
        authorOnly: uri(j['authorOnly']),
      );
}

abstract interface class CatalogSnapshots {
  Future<ContentPage?> cachedFeed(FeedQuery query, int page, {Uri? pageUrl});
  Future<CatalogItem?> refreshDetail(
    String id, {
    bool includeActorWorks = true,
  });
}

abstract interface class ForumSnapshots {
  Future<ForumThreadPage?> cachedThread(String id, {Uri? pageUrl});
}

String feedCacheKey(String owner, FeedQuery q, int page, Uri? url) =>
    'v1/feed/$owner/${Uri(queryParameters: {'kind': q.kind.name, 'keyword': q.keyword.trim(), 'filter': q.filter ?? '', 'board': q.board?.name ?? '', 'order': q.order.name, 'pins': '${q.pinnedOnly}', 'range': q.movieRange.name, if (q.movieSource != MovieSource.regular) 'source': q.movieSource.name, 'activity': q.activity.name, 'digest': '${q.digestOnly}', 'polls': '${q.pollsOnly}', 'page': '$page', 'url': url?.toString() ?? ''}).query}';
