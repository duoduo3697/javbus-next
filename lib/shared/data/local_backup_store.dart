/// Database-independent snapshot used by the versioned backup adapters.
/// Credentials and platform grants never live in these four collections.
class LocalBackupSnapshot {
  const LocalBackupSnapshot({
    this.preferBackup = false,
    this.records = const {},
    this.drafts = const {},
    this.favorites = const {},
    this.history = const {},
    this.replacements = const {},
  });
  final bool preferBackup;
  final Map<String, String> records, drafts;
  final Map<String, Set<String>> favorites;
  final Map<String, Map<String, int>> history;

  /// Explicit compare-and-swap for a merged index, never a blanket overwrite.
  final Map<String, ({String? before, String after})> replacements;
}

class LocalBackupMerge {
  const LocalBackupMerge(this.added, this.duplicates, this.conflicts);
  final int added, duplicates, conflicts;
}

/// Optional capability: ordinary LocalStore test substitutes remain unchanged.
abstract interface class LocalBackupStore {
  Future<LocalBackupSnapshot> backupSnapshot();
  Future<LocalBackupMerge> mergeBackup(LocalBackupSnapshot snapshot);
}
