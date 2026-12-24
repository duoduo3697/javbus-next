import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../auth/site_favorites.dart';
import '../auth/auth_repository.dart';
import '../profile/profile_repository.dart';

/// Recognition hints are local to an account; the site ID alone selects works.
class MakerEntry {
  const MakerEntry(
    this.maker, {
    this.followed = false,
    this.alias = '',
    this.prefixes = const [],
  });
  final CatalogVendor maker;
  final bool followed;
  final String alias;
  final List<String> prefixes;
  String get displayName => alias.isEmpty ? maker.name : alias;
  MakerEntry copy({
    CatalogVendor? maker,
    bool? followed,
    String? alias,
    List<String>? prefixes,
  }) => MakerEntry(
    maker ?? this.maker,
    followed: followed ?? this.followed,
    alias: alias ?? this.alias,
    prefixes: prefixes ?? this.prefixes,
  );
}

class MakerFollows {
  const MakerFollows({this.entries = const {}, this.selected});
  final Map<String, MakerEntry> entries;
  final String? selected;
}

final makerFollowsProvider =
    AsyncNotifierProvider<MakerFollowsController, MakerFollows>(
      MakerFollowsController.new,
    );

final makerLoginSyncProvider = FutureProvider<void>((ref) async {
  final session = ref.watch(
    profileProvider.select(
      (p) => (p.asData?.value.owner, p.asData?.value.sessionValid),
    ),
  );
  final auth = ref.watch(authRepositoryProvider);
  if (auth == null ||
      session.$2 != true ||
      auth.loginRevision != auth.revision) {
    return;
  }
  await ref.read(makerFollowsProvider.future);
  if (!ref.mounted || !auth.verified || auth.loginRevision != auth.revision) {
    return;
  }
  await ref.read(makerFollowsProvider.notifier).refreshAll();
}, retry: (_, _) => null);

List<String> recentMakerPrefixes(List<CatalogItem> items) {
  final counts = <String, int>{};
  for (final item in items) {
    final code = item.movieCode?.trim().toUpperCase() ?? '';
    final match = RegExp(r'^([A-Z]{2,12})-\d{2,8}$').firstMatch(code);
    if (match != null) {
      counts.update(match[1]!, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final prefixes = counts.keys.toList()
    ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  return prefixes.take(3).toList();
}

class MakerFollowsController extends AsyncNotifier<MakerFollows> {
  String? _owner;
  int _generation = 0;
  Future<void> _pending = Future.value();
  @override
  Future<MakerFollows> build() async {
    final owner = ref.watch(
      profileProvider.select((p) => p.asData?.value.owner),
    );
    _owner = owner;
    _generation++;
    if (owner == null || !owner.startsWith('javbus:user:')) {
      return const MakerFollows();
    }
    final key = 'maker-follows/$owner';
    final raw = await ref.read(localStoreProvider).readRecord(key);
    if (raw == null) return const MakerFollows();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final entries = <String, MakerEntry>{};
    for (final entry in (data['entries'] as Map<String, dynamic>).entries) {
      final v = entry.value as Map<String, dynamic>;
      if (!entry.key.startsWith('javbus:studio:') &&
          !entry.key.startsWith('javbus:series:') &&
          !entry.key.startsWith('javbus:label:')) {
        continue;
      }
      entries[entry.key] = MakerEntry(
        CatalogVendor(id: entry.key, name: v['name'] as String),
        followed: v['followed'] == true,
        alias: v['alias'] as String? ?? '',
        prefixes: List<String>.from(v['prefixes'] as List? ?? []),
      );
    }
    final selected = data['selected'] as String?;
    return MakerFollows(
      entries: entries,
      selected:
          entries[selected]?.followed == true &&
              selected?.startsWith('javbus:label:') != true
          ? selected
          : null,
    );
  }

  Future<void> _change(Future<MakerFollows> Function(MakerFollows) update) {
    final owner = _owner;
    final generation = _generation;
    final operation = _pending.then((_) async {
      final before = await future;
      if (!ref.mounted ||
          generation != _generation ||
          owner == null ||
          !owner.startsWith('javbus:user:')) {
        throw const CatalogFailure('请先登录');
      }
      final next = await update(before);
      if (!ref.mounted || generation != _generation || _owner != owner) {
        throw const CatalogFailure('账号已改变，请重试');
      }
      await ref
          .read(localStoreProvider)
          .writeRecord(
            'maker-follows/$owner',
            jsonEncode({
              'selected': next.selected,
              'entries': {
                for (final e in next.entries.entries)
                  e.key: {
                    'name': e.value.maker.name,
                    'followed': e.value.followed,
                    'alias': e.value.alias,
                    'prefixes': e.value.prefixes,
                  },
              },
            }),
          );
      if (ref.mounted && generation == _generation && _owner == owner) {
        state = AsyncData(next);
      }
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> refreshAll() async {
    final read = ref.read(siteFavoritesProvider)?.vendorReader();
    if (read == null) throw const CatalogFailure('请先登录');
    Object? failure;
    await _change((before) async {
      final groups = await Future.wait([
        for (final kind in ['studio', 'series', 'label'])
          () async {
            try {
              return (kind, await read(kind));
            } catch (e) {
              failure ??= e;
              return null;
            }
          }(),
      ]);
      var next = before;
      for (final group in groups.nonNulls) {
        next = _merge(next, group.$1, group.$2);
      }
      return next;
    });
    if (failure != null) throw failure!;
  }

  Future<void> refresh({bool series = false, bool publisher = false}) async {
    final read = ref.read(siteFavoritesProvider)?.vendorReader();
    if (read == null) throw const CatalogFailure('请先登录');
    await _refresh(
      publisher
          ? 'label'
          : series
          ? 'series'
          : 'studio',
      read,
    );
  }

  Future<void> _refresh(String kind, VendorReader read) =>
      _change((before) async => _merge(before, kind, await read(kind)));

  MakerFollows _merge(
    MakerFollows before,
    String kind,
    List<CatalogVendor> makers,
  ) {
    final prefix = 'javbus:$kind:';
    final entries = {
      for (final e in before.entries.entries)
        e.key: e.key.startsWith(prefix)
            ? e.value.copy(followed: false)
            : e.value,
    };
    for (final maker in makers) {
      entries[maker.id] = (entries[maker.id] ?? MakerEntry(maker)).copy(
        maker: maker,
        followed: true,
      );
    }
    return MakerFollows(
      entries: entries,
      selected: entries[before.selected]?.followed == true
          ? before.selected
          : null,
    );
  }

  Future<void> setFollow(CatalogVendor maker, String source, bool selected) =>
      _change((before) async {
        final remote = ref.read(siteFavoritesProvider);
        if (remote == null) throw const CatalogFailure('请先登录');
        if (maker.id.startsWith('javbus:label:')) {
          await remote.setPublisher(maker, source, selected);
        } else if (maker.id.startsWith('javbus:series:')) {
          await remote.setSeries(maker, source, selected);
        } else {
          await remote.setMaker(maker, source, selected);
        }
        return MakerFollows(
          entries: {
            ...before.entries,
            maker.id: (before.entries[maker.id] ?? MakerEntry(maker)).copy(
              maker: maker,
              followed: selected,
            ),
          },
          selected: !selected && before.selected == maker.id
              ? null
              : before.selected,
        );
      });

  Future<void> select(String? id) => _change((before) async {
    if (id != null &&
        (id.startsWith('javbus:label:') ||
            before.entries[id]?.followed != true)) {
      throw const CatalogFailure('请先收藏此制作商或系列');
    }
    return MakerFollows(entries: before.entries, selected: id);
  });
  Future<void> rename(String id, String alias) => _change((before) async {
    final entry = before.entries[id];
    if (entry == null) return before;
    return MakerFollows(
      entries: {
        ...before.entries,
        id: entry.copy(alias: alias.trim()),
      },
      selected: before.selected,
    );
  });
  Future<void> rememberPrefixes(String id, List<CatalogItem> items) => _change((
    before,
  ) async {
    final entry = before.entries[id];
    final prefixes = recentMakerPrefixes(items);
    if (entry == null || !id.startsWith('javbus:studio:') || prefixes.isEmpty) {
      return before;
    }
    return MakerFollows(
      entries: {
        ...before.entries,
        id: entry.copy(prefixes: prefixes),
      },
      selected: before.selected,
    );
  });
}
