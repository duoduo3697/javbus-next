"""Run the application's summary cleanup against SQLite without a platform channel."""

from pathlib import Path
import re
import sqlite3
import unittest


class SummaryCleanupTest(unittest.TestCase):
    def setUp(self):
        source = (Path(__file__).resolve().parents[1] / "lib/shared/data/local_store.dart").read_text()
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        for ddl in re.findall(r"'(CREATE (?:TABLE|INDEX) [^']+)'", source):
            self.db.execute(ddl)
        # The Dart channel test checks the exact argument list and batch sizes.
        method = source.split("Future<void> _removeUnused(")[1]
        self.statement = method.split("'''")[1]
        if hasattr(self.db, "setlimit"):
            self.db.setlimit(sqlite3.SQLITE_LIMIT_VARIABLE_NUMBER, 999)

    def clean(self, ids):
        sql = self.statement.replace("$values", ",".join(["(?)"] * len(ids)))
        return self.db.execute(sql, ids).rowcount

    def keys(self):
        return {row[0] for row in self.db.execute("SELECT key FROM feature_data")}

    def test_all_accounts_and_history_kinds_protect_summaries(self):
        ids = ["a", "b", "c", "shared", "not-in-batch", "带空格 '_%"]
        summaries = ["catalog-summary/" + i for i in ids]
        other = ["forum-reading/shared", "backup-media-id/a", "catalog-summary/a-suffix"]
        self.db.executemany("INSERT INTO feature_data VALUES (?, 'x')",
                            [(k,) for k in summaries + other])
        self.db.executemany("INSERT INTO favorites VALUES (?, ?)",
                            [("one", "a"), ("two", "b"), ("one", "shared"), ("two", "shared")])
        self.db.executemany("INSERT INTO history VALUES (?, ?, 1)",
                            [("c", "post"), ("shared", "movie")])
        self.assertEqual(self.clean(["a", "b", "c", "shared", ids[-1], ids[-1]]), 1)
        self.assertEqual(self.keys(), set(summaries[:-1] + other))
        self.db.execute("DELETE FROM favorites")
        self.assertEqual(self.clean(["shared"]), 0)
        self.db.execute("DELETE FROM history")
        self.assertEqual(self.clean(["shared"]), 1)
        self.assertEqual(self.keys(), set(summaries[:-1] + other) - {"catalog-summary/shared"})

    def test_full_batch_keeps_other_keys_and_rolls_back(self):
        ids = [f"javbus:movie:{i}" for i in range(501)]
        keys = ["catalog-summary/" + i for i in ids]
        self.db.executemany("INSERT INTO feature_data VALUES (?, 'x')", [(k,) for k in keys])
        self.db.commit()
        self.assertEqual(self.clean(ids[:500]), 500)
        self.assertEqual(self.keys(), {keys[500]})
        self.db.rollback()
        self.assertEqual(self.keys(), set(keys))
