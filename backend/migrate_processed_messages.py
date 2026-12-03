"""
Migration: make SMS idempotency per-user.

`processed_messages.msg_hash` was declared UNIQUE globally, so the first
user in the whole system to receive a given scam text consumed that hash
and every subsequent recipient was answered with
{"status": "ignored", "reason": "duplicate"} — no stored analysis, no
alert, no risk update. Scam campaigns send identical text to thousands of
numbers, so in practice only one user per campaign was ever protected.

This gives the table a `user_id` column and a composite unique constraint
on (user_id, msg_hash). SQLite cannot drop an inline UNIQUE, so the table
is recreated.

Existing rows carry no user attribution and cannot be assigned
retroactively, so they are discarded. The only consequence is that a
message processed before the migration may be processed once more.

The script is idempotent and resumable: pysqlite autocommits DDL, so a
failure part-way leaves the database in an intermediate state, and
re-running must finish the job rather than start over. Run it from the
backend directory:

    python migrate_processed_messages.py
"""
import sys

from sqlalchemy import inspect, text

from database.engine import engine

_NEW_TABLE_DDL = """
CREATE TABLE processed_messages (
    id INTEGER NOT NULL PRIMARY KEY,
    user_id INTEGER REFERENCES users(id),
    msg_hash VARCHAR(64) NOT NULL,
    label VARCHAR(20) NOT NULL,
    created_at DATETIME,
    CONSTRAINT uq_processed_user_hash UNIQUE (user_id, msg_hash)
)
"""

_INDEXES = {
    "ix_processed_messages_msg_hash":
        "CREATE INDEX ix_processed_messages_msg_hash "
        "ON processed_messages (msg_hash)",
    "ix_processed_messages_user_id":
        "CREATE INDEX ix_processed_messages_user_id "
        "ON processed_messages (user_id)",
}


def _tables(conn):
    return {r[0] for r in conn.execute(
        text("SELECT name FROM sqlite_master WHERE type='table'")
    )}


def _indexes(conn, table=None):
    if table is None:
        rows = conn.execute(
            text("SELECT name FROM sqlite_master WHERE type='index'")
        )
    else:
        rows = conn.execute(
            text("SELECT name FROM sqlite_master "
                 "WHERE type='index' AND tbl_name=:t"),
            {"t": table},
        )
    return {r[0] for r in rows if r[0] and not r[0].startswith("sqlite_")}


def migrate():
    inspector = inspect(engine)
    if "processed_messages" not in inspector.get_table_names():
        print("processed_messages does not exist — nothing to migrate.")
        print("It will be created correctly on next startup.")
        return 0

    if engine.dialect.name != "sqlite":
        print(f"Dialect is {engine.dialect.name!r}, not sqlite. Run manually:")
        print("  ALTER TABLE processed_messages "
              "ADD COLUMN user_id INTEGER REFERENCES users(id);")
        print("  DROP INDEX IF EXISTS ix_processed_messages_msg_hash;")
        print("  CREATE UNIQUE INDEX uq_processed_user_hash "
              "ON processed_messages (user_id, msg_hash);")
        print("  CREATE INDEX ix_processed_messages_msg_hash "
              "ON processed_messages (msg_hash);")
        return 1

    with engine.connect() as conn:
        columns = {c["name"] for c in inspector.get_columns("processed_messages")}
        migrated = "user_id" in columns

        if not migrated:
            rows = conn.execute(
                text("SELECT COUNT(*) FROM processed_messages")
            ).scalar() or 0
            print(f"Rebuilding processed_messages "
                  f"({rows} unattributed row(s) discarded).")

            # Drop the old table outright: its rows cannot be attributed to
            # a user, and dropping takes its indexes with it, which a
            # RENAME would leave behind holding the names we need.
            conn.execute(text("DROP TABLE processed_messages"))
            conn.commit()
            conn.execute(text(_NEW_TABLE_DDL))
            conn.commit()
            print("  table recreated with (user_id, msg_hash) unique.")
        else:
            print("processed_messages.user_id already present.")

        # Clean up a leftover from an interrupted earlier run.
        if "processed_messages_old" in _tables(conn):
            print("  dropping leftover processed_messages_old.")
            conn.execute(text("DROP TABLE processed_messages_old"))
            conn.commit()

        present = _indexes(conn, "processed_messages")
        all_index_names = _indexes(conn)
        for name, ddl in _INDEXES.items():
            if name in present:
                continue
            if name in all_index_names:
                # Attached to some other table by an interrupted run.
                print(f"  dropping stale index {name}.")
                conn.execute(text(f"DROP INDEX {name}"))
                conn.commit()
            print(f"  creating index {name}.")
            conn.execute(text(ddl))
            conn.commit()

    print("Done. SMS idempotency is now per-user.")
    return 0


if __name__ == "__main__":
    sys.exit(migrate())
