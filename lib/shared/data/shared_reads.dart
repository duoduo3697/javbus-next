import 'package:dio/dio.dart' show CancelToken;

/// Coalesce only in-flight reads. Each caller can leave independently. Reads
/// without a caller token (e.g. an explicit action) always stay to completion.
class SharedReads<K, V> {
  final _pending = <K, _Read<V>>{};

  Future<V> run(
    K key,
    Future<V> Function(CancelToken transport) start, {
    CancelToken? reader,
  }) {
    if (reader?.cancelError case final error?) return Future.error(error);
    final read = _pending.putIfAbsent(key, () {
      final entry = _Read<V>();
      entry.result = Future.sync(() => start(entry.transport)).whenComplete(() {
        entry.done = true;
        if (identical(_pending[key], entry)) _pending.remove(key);
      });
      return entry;
    });
    read.readers++;
    if (reader == null) return read.result;
    return Future.any([
      read.result,
      reader.whenCancel.then<V>((error) {
        if (!read.done && --read.readers == 0) {
          // A retry can replace this entry before the old HTTP call settles.
          if (identical(_pending[key], read)) _pending.remove(key);
          read.transport.cancel();
        }
        throw error;
      }),
    ]);
  }

  // Invalidation detaches requests without aborting existing consumers.
  void remove(K key) => _pending.remove(key);
  void removeWhere(bool Function(K) test) =>
      _pending.removeWhere((key, _) => test(key));
  void clear() => _pending.clear();
}

class _Read<V> {
  final transport = CancelToken();
  late final Future<V> result;
  int readers = 0;
  bool done = false;
}
