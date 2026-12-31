import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/movie_identity.dart';
import '../../shared/state/app_state.dart';
import '../javdb/supplement_state.dart';
import 'profile_repository.dart';

/// Same identity as the duplicate picker. Site record IDs are never rewritten.
String favoriteMovieKey(CatalogItem item) {
  final code = normalizeMovieCode(item.movieCode ?? '');
  return code.isEmpty ? item.id : code;
}

typedef PlaylistScope = ({
  String owner,
  MovieSource source,
  String? supplement,
});

final playlistScopeProvider = Provider.autoDispose.family((
  Ref ref,
  MovieSource source,
) {
  final owner = ref.watch(profileProvider.select((p) => p.asData?.value.owner));
  final available = ref.watch(supplementAvailableProvider);
  if (owner == null || (source == MovieSource.fc2 && !available)) return null;
  ref.watch(supplementStatusProvider);
  return (
    owner: owner,
    source: source,
    supplement: available ? ref.watch(supplementSessionProvider)?.owner : null,
  );
});

String playlistKey(PlaylistScope scope) {
  final db = scope.supplement;
  final suffix = db == null ? '' : '.${base64Url.encode(utf8.encode(db))}';
  return 'favorite-playlists/${scope.owner}/${scope.source.name}$suffix';
}

class FavoritePlaylist {
  const FavoritePlaylist(this.id, this.name, this.members);
  final String id, name;
  final Set<String> members;

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'members': members.toList(),
  };

  static List<FavoritePlaylist> decode(String? data) {
    if (data == null) return const [];
    final ids = <String>{}, members = <String>{};
    final result = <FavoritePlaylist>[];
    for (final row in jsonDecode(data) as List) {
      if (row case {
        'id': final String id,
        'name': final String name,
        'members': final List items,
      }) {
        if (id.isNotEmpty &&
            ids.add(id) &&
            name.trim().isNotEmpty &&
            name.runes.length <= 160 &&
            items.isNotEmpty &&
            items.every(
              (key) => key is String && key.isNotEmpty && members.add(key),
            )) {
          result.add(
            FavoritePlaylist(
              id,
              name,
              Set<String>.unmodifiable(items.cast<String>()),
            ),
          );
          continue;
        }
      }
      throw const FormatException('片单数据无效');
    }
    return List.unmodifiable(result);
  }
}

final playlistsProvider = AsyncNotifierProvider.autoDispose
    .family<FavoritePlaylists, List<FavoritePlaylist>, PlaylistScope>(
      FavoritePlaylists.new,
    );

class FavoritePlaylists extends AsyncNotifier<List<FavoritePlaylist>> {
  FavoritePlaylists(this.scope);
  final PlaylistScope scope;
  bool _saving = false;
  @override
  Future<List<FavoritePlaylist>> build() async => FavoritePlaylist.decode(
    await ref.watch(localStoreProvider).readRecord(playlistKey(scope)),
  );

  /// Replace only the edited list. Stale editors cannot undo a later edit.
  Future<void> save({
    FavoritePlaylist? previous,
    required String name,
    required Set<String> members,
  }) async {
    if (_saving ||
        state.asData == null ||
        ref.read(playlistScopeProvider(scope.source)) != scope) {
      throw const CatalogFailure('片单暂不可用，请稍后重试');
    }
    final all = state.requireValue;
    if (previous != null && !all.contains(previous)) {
      throw const CatalogFailure('片单已变更，请重新打开');
    }
    if (name.trim().isEmpty ||
        name.runes.length > 160 ||
        (previous == null && members.isEmpty)) {
      throw const CatalogFailure('请填写片单名称并选择影片');
    }
    for (final other in all) {
      if (other != previous && other.members.any(members.contains)) {
        throw const CatalogFailure('所选影片已加入其他片单');
      }
    }
    final updated = FavoritePlaylist(
      previous?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name.trim(),
      Set.unmodifiable(members),
    );
    final next = [
      for (final entry in all)
        if (entry != previous) entry else if (members.isNotEmpty) updated,
      if (previous == null) updated,
    ];
    final keep = ref.keepAlive();
    _saving = true;
    try {
      await ref
          .read(localStoreProvider)
          .writeRecord(
            playlistKey(scope),
            next.isEmpty ? null : jsonEncode(next),
          );
      if (ref.mounted) state = AsyncData(List.unmodifiable(next));
    } finally {
      _saving = false;
      keep.close();
    }
  }
}
