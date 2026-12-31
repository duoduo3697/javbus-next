"""Execute sqflite test-channel calls against one private, in-memory database."""

import json
import sqlite3
import sys

db = sqlite3.connect(":memory:", isolation_level=None)
db.row_factory = sqlite3.Row
if hasattr(db, "setlimit"):
    db.setlimit(sqlite3.SQLITE_LIMIT_VARIABLE_NUMBER, 999)


def run(method, args):
    if method == "batch":
        results = []
        for operation in args["operations"]:
            result = run(operation["method"], operation)
            if not args.get("noResult"):
                results.append({"result": result})
        return results or None
    cursor = db.execute(args["sql"], args.get("arguments") or ())
    if method == "query":
        return [dict(row) for row in cursor]
    if method == "insert":
        return cursor.lastrowid
    if method == "update":
        return cursor.rowcount
    return None


for line in sys.stdin:
    try:
        value = run(*json.loads(line))
        print(json.dumps({"value": value, "changes": db.total_changes}), flush=True)
    except sqlite3.Error as error:
        print(json.dumps({"error": str(error)}), flush=True)
