import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import 'supplement_session.dart';
import 'browse_filter.dart';

final supplementSessionProvider = Provider<SupplementSession?>((ref) => null);

final supplementStatusProvider = NotifierProvider<SupplementStatus, int>(
  SupplementStatus.new,
);

class SupplementStatus extends Notifier<int> {
  @override
  int build() {
    final session = ref.watch(supplementSessionProvider);
    void changed() {
      if (ref.mounted) state++;
    }

    session?.addListener(changed);
    ref.onDispose(() => session?.removeListener(changed));
    return 0;
  }
}

final supplementAvailableProvider = Provider<bool>((ref) {
  ref.watch(supplementStatusProvider);
  return ref.watch(supplementSessionProvider)?.available == true;
});

final librarySourceProvider = NotifierProvider<LibrarySource, MovieSource>(
  LibrarySource.new,
);

class LibrarySource extends Notifier<MovieSource> {
  @override
  MovieSource build() =>
      ref.watch(supplementAvailableProvider) &&
          ref.read(preferencesProvider).getString('library.source') == 'fc2'
      ? MovieSource.fc2
      : MovieSource.regular;

  Future<void> select(MovieSource value) async {
    if (value == MovieSource.fc2 && !ref.read(supplementAvailableProvider)) {
      throw const CatalogFailure('当前内容暂不可用');
    }
    if (!await ref
        .read(preferencesProvider)
        .setString('library.source', value.name)) {
      throw const CatalogFailure('筛选未保存，请重试');
    }
    if (value == MovieSource.fc2 && !ref.read(supplementAvailableProvider)) {
      return;
    }
    state = value;
  }
}

final fc2MovieRangeProvider = NotifierProvider<Fc2MovieRange, MovieRange>(
  Fc2MovieRange.new,
);

class Fc2MovieRange extends MovieRangeController {
  Fc2MovieRange() : super('library.fc2.movieRange', MovieRange.all);

  @override
  MovieRange get fallback {
    try {
      final saved = BrowseFilter.parse(
        ref.read(preferencesProvider).getString('browse.3') ?? '',
      );
      return saved.zone == 3 && saved.flags.contains('m')
          ? MovieRange.magnet
          : MovieRange.all;
    } on Object {
      return MovieRange.all;
    }
  }
}
