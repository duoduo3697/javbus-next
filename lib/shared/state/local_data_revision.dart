import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Local import notifications do not change authentication or initiate a sync.
final localDataRevisionProvider = NotifierProvider<LocalDataRevision, int>(
  LocalDataRevision.new,
);

class LocalDataRevision extends Notifier<int> {
  @override
  int build() => 0;
  void changed() => state++;
}
