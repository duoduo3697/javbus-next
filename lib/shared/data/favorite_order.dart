import 'local_store.dart';

/// Device action time, never a website collection date. Each site's account
/// keeps its own records; the combined presentation can compare confirmed actions.
Future<void> recordFavoriteAction(
  LocalStore store,
  String owner,
  String id,
  bool selected,
) => store.writeRecord(
  'favorite-action/$owner/$id',
  selected ? DateTime.now().microsecondsSinceEpoch.toString() : null,
);

Future<Map<String, int>> favoriteActionOrder(
  LocalStore store,
  String owner,
) async {
  final prefix = 'favorite-action/$owner/';
  return {
    for (final entry in (await store.records(prefix)).entries)
      if (int.tryParse(entry.value) case final int time when time > 0)
        entry.key.substring(prefix.length): -time,
  };
}
