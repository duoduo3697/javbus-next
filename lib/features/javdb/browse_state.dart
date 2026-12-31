import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import 'browse_filter.dart';
import 'supplement_catalog.dart';
import 'supplement_state.dart';

final browseFilterProvider =
    NotifierProvider.family<BrowseFilters, BrowseFilter, int>(
      BrowseFilters.new,
    );

class BrowseFilters extends Notifier<BrowseFilter> {
  BrowseFilters(this.zone);
  final int zone;
  @override
  BrowseFilter build() {
    if (!const [0, 3].contains(zone)) throw ArgumentError.value(zone);
    final range = ref.watch(
      zone == 3 ? fc2MovieRangeProvider : dbMovieRangeProvider,
    );
    final prefs = ref.read(preferencesProvider);
    try {
      final value = BrowseFilter.parse(prefs.getString('browse.$zone') ?? '');
      if (value.zone == zone) {
        return value.copyWith(
          flags: [
            ...value.flags.where((f) => f != 'm'),
            if (range == MovieRange.magnet) 'm',
          ],
        );
      }
    } on Object {
      /* Old range preferences remain a valid initial condition. */
    }
    return BrowseFilter(
      zone: zone,
      flags: range == MovieRange.magnet ? ['m'] : [],
    );
  }

  Future<void> select(BrowseFilter value) async {
    final validated = BrowseFilter.parse(value.key);
    if (validated.zone != zone || validated.entity != null) {
      throw const CatalogFailure('筛选分区不匹配');
    }
    await ref
        .read(
          zone == 3
              ? fc2MovieRangeProvider.notifier
              : dbMovieRangeProvider.notifier,
        )
        .select(
          validated.flags.contains('m') ? MovieRange.magnet : MovieRange.all,
          beforePublish: () async {
            if (!await ref
                .read(preferencesProvider)
                .setString('browse.$zone', validated.key)) {
              throw const CatalogFailure('筛选未保存，请重试');
            }
          },
        );
    if (ref.mounted) state = validated;
  }
}

final browseTagsProvider = FutureProvider.autoDispose
    .family<List<BrowseTagGroup>, int>((ref, zone) async {
      ref.watch(supplementStatusProvider);
      if (!ref.watch(supplementAvailableProvider)) {
        throw const CatalogAccessFailure('当前内容暂不可用');
      }
      final repo = ref.watch(catalogProvider);
      if (repo is! SupplementCatalog) throw const CatalogFailure('筛选目录暂不可用');
      return repo.fetchBrowseTags(zone);
    }, retry: (_, _) => null);
