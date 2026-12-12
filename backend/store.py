import json
import sqlite3
import time

SUBSCRIPTION_TTL = 90 * 86400
from contextlib import contextmanager


@contextmanager
def connect(path):
    db = sqlite3.connect(path, timeout=15)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA foreign_keys=ON")
    db.execute("PRAGMA secure_delete=ON")
    try:
        with db:
            yield db
    finally:
        db.close()


def setup(db):
    db.executescript("""
    PRAGMA journal_mode=WAL;
    CREATE TABLE IF NOT EXISTS circulars(url TEXT PRIMARY KEY, published TEXT NOT NULL, payload TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS devices(token TEXT PRIMARY KEY, quietStart INTEGER, quietEnd INTEGER);
    CREATE TABLE IF NOT EXISTS mail_devices(token TEXT PRIMARY KEY, address TEXT NOT NULL, cursor TEXT NOT NULL, checked INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS pending(token TEXT REFERENCES devices ON DELETE CASCADE,
      url TEXT REFERENCES circulars, PRIMARY KEY(token,url));
    CREATE TABLE IF NOT EXISTS state(name TEXT PRIMARY KEY, value TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS validators(url TEXT PRIMARY KEY, etag TEXT, modified TEXT);
    """)


    # Existing subscriptions receive a single grace period at migration.
    for table in ("devices", "mail_devices"):
        if "renewed" not in {row["name"] for row in db.execute(f"PRAGMA table_info({table})")}:
            db.execute(f"ALTER TABLE {table} ADD COLUMN renewed INTEGER NOT NULL DEFAULT 0")
            db.execute(f"UPDATE {table} SET renewed=unixepoch()")
    expire_subscriptions(db)


def expire_subscriptions(db):
    cutoff = int(time.time()) - SUBSCRIPTION_TTL
    db.execute("DELETE FROM devices WHERE renewed <= ?", (cutoff,))
    db.execute("DELETE FROM mail_devices WHERE renewed <= ?", (cutoff,))


def ingest(db, items):
    seeded = db.execute("SELECT 1 FROM state WHERE name='seeded'").fetchone()
    for item in items:
        payload = json.dumps(item, ensure_ascii=False, sort_keys=True)
        old = db.execute("SELECT payload FROM circulars WHERE url=?", (item["url"],)).fetchone()
        if old and old[0] == payload:
            continue
        db.execute("""INSERT INTO circulars VALUES(?,?,?) ON CONFLICT(url) DO UPDATE SET
                   published=excluded.published,payload=excluded.payload""", (item["url"], item["published"], payload))
        if seeded and not old:
            db.execute("INSERT OR IGNORE INTO pending SELECT token,? FROM devices", (item["url"],))
    if items:
        db.execute("INSERT OR IGNORE INTO state VALUES('seeded','1')")


def quiet(hour, start, end):
    if start == end:
        return False
    return start <= hour < end if start < end else hour >= start or hour < end

