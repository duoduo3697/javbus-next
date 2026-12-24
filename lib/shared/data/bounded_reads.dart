/// Keep site order, stop scheduling on failure, and drain already-started reads.
Future<List<R>> boundedReads<T, R>(
  List<T> rows,
  Future<R> Function(T) read, {
  int limit = 3,
}) async {
  assert(limit > 0);
  final results = List<R?>.filled(rows.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < rows.length) {
      final index = next++;
      try {
        results[index] = await read(rows[index]);
      } catch (_) {
        next = rows.length;
        rethrow;
      }
    }
  }

  await Future.wait([
    for (var i = 0; i < limit && i < rows.length; i++) worker(),
  ]);
  return results.cast<R>();
}
