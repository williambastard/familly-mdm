"""Opaque Android archives. Only the current release of a slot is readable."""

import base64
import hashlib
import hmac
import json
import re
import shutil
import sqlite3
import sys
import threading
import time
from pathlib import Path

import families


ROUTE = re.compile(
    r"/v1/([0-9a-f]{32})/apks/([0-9a-f]{32})"
    r"(?:/([0-9a-f]{32})/(0|[1-9][0-9]?|1[01][0-9]|12[0-7]))?"
)
MIB = 1024 * 1024
MAX_CHUNK = 4 * MIB + 28
MAX_CHUNKS = 128
MAX_MANIFEST = 64 * 1024
MAX_JSON = MAX_MANIFEST + 1024
MAX_PUBLISHED = 6 * 1024 * MIB
MAX_TEMPORARY = 2 * 1024 * MIB
MAX_SLOTS = 1024
MAX_TRACKED_SLOTS = 16384
MAX_INCOMPLETE = 64
MAX_INCOMPLETE_PER_SLOT = 3
MAX_VERSIONS_PER_SLOT = 4096
TTL = 24 * 60 * 60
# Allow a full 120-second chunk transfer and a retry before recycling a slot.
IDLE_ON_SATURATION = 5 * 60
MAX_CLOCK_SKEW_MS = 5 * 60 * 1000


class Revoked(Exception):
    """This approval predates an uninstall, or is missing on a revoked slot."""


def timestamps(headers, deleting, now):
    latest = int(now * 1000) + MAX_CLOCK_SKEW_MS

    def field(name):
        values = headers.get_all(name, [])
        if not values:
            return 0
        if len(values) != 1 or not re.fullmatch("[1-9][0-9]{0,15}", values[0]):
            raise ValueError()
        value = int(values[0])
        if value > latest:
            raise ValueError()
        return value

    issued = field("X-Familly-Approval")
    removed = field("X-Familly-Removed")
    if deleting:
        if not 0 < issued <= removed:
            raise ValueError()
    elif removed:
        raise ValueError()
    return issued, removed


def authorized(slot, headers):
    secrets = headers.get_all("X-Familly-Archive", [])
    if len(secrets) != 1 or not re.fullmatch("[0-9a-f]{64}", secrets[0]):
        return False
    expected = hashlib.sha256(bytes.fromhex(secrets[0])).hexdigest()[:32]
    return hmac.compare_digest(slot, expected)


def decode(raw):
    data = families.decode(raw)
    if (data.keys() != {"version", "upload", "chunks", "manifest"}
            or type(data["version"]) is not int or not 1 <= data["version"] < 2**63
            or type(data["chunks"]) is not int or not 1 <= data["chunks"] <= MAX_CHUNKS
            or not isinstance(data["upload"], str) or not re.fullmatch("[0-9a-f]{32}", data["upload"])):
        raise ValueError()
    value = data["manifest"]
    if not isinstance(value, str) or not 0 < len(value) < MAX_MANIFEST or not value.isascii():
        raise ValueError()
    # Require the canonical URL-safe alphabet, no padding, and zero unused bits.
    encoded = value.encode("ascii")
    decoded = base64.b64decode(encoded + b"=" * (-len(encoded) % 4), altchars=b"-_", validate=True)
    if base64.urlsafe_b64encode(decoded).rstrip(b"=") != encoded:
        raise ValueError()
    return data


class Archives:
    """Keep large writes independent from mailbox delivery and family registrations."""

    def __init__(self, database, clock=time.time):
        self.clock = clock
        self.lock = threading.Lock()
        self.transfers = threading.BoundedSemaphore(4)
        path = ":memory:" if database == ":memory:" else Path(str(database) + ".archives")
        self.directory = None if path == ":memory:" else path.parent
        self.db = sqlite3.connect(path, check_same_thread=False)
        # A nullable version denotes staging. Retire published IDs until uninstall.
        self.db.executescript("""
            PRAGMA foreign_keys = ON;
            PRAGMA auto_vacuum = FULL;
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS uploads (
                slot TEXT NOT NULL, upload TEXT NOT NULL, started REAL NOT NULL,
                size INTEGER NOT NULL, version INTEGER, publication BLOB, last_activity REAL,
                issued INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY(slot,upload)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS revocations (
                slot TEXT PRIMARY KEY, removed INTEGER NOT NULL
            ) WITHOUT ROWID;
            CREATE UNIQUE INDEX IF NOT EXISTS current_release ON uploads(slot)
                WHERE publication IS NOT NULL;
            CREATE INDEX IF NOT EXISTS incomplete ON uploads(started)
                WHERE version IS NULL;
            CREATE INDEX IF NOT EXISTS occupied ON uploads(size)
                WHERE size>0;
            CREATE TABLE IF NOT EXISTS pieces (
                slot TEXT NOT NULL, upload TEXT NOT NULL, idx INTEGER NOT NULL,
                data BLOB NOT NULL, PRIMARY KEY(slot,upload,idx),
                FOREIGN KEY(slot,upload) REFERENCES uploads(slot,upload) ON DELETE CASCADE
            );
        """)
        with self.db:
            self.db.execute("BEGIN IMMEDIATE")
            columns = {row[1] for row in self.db.execute("PRAGMA table_info(uploads)")}
            if "last_activity" not in columns:
                # The old schema recorded only the first chunk. Give transfers
                # already in progress a full grace period during the upgrade.
                self.db.execute("ALTER TABLE uploads ADD COLUMN last_activity REAL")
                self.db.execute("UPDATE uploads SET last_activity=? WHERE version IS NULL", (self.clock(),))
            if "issued" not in columns:
                self.db.execute("ALTER TABLE uploads ADD COLUMN issued INTEGER NOT NULL DEFAULT 0")
        page = self.db.execute("PRAGMA page_size").fetchone()[0]
        self.db.execute(f"PRAGMA max_page_count={9 * 1024 * MIB // page}")
        self.stopping = threading.Event()
        self.collector = threading.Thread(target=self._collect, daemon=True)

    def _collect(self):
        # Deleting a large expired upload must not block the HTTP accept loop.
        while not self.stopping.is_set():
            try:
                self.expire()
            except sqlite3.Error:
                print("Nettoyage des archives interrompu, nouvel essai prévu.", file=sys.stderr)
            self.stopping.wait(60)

    def expire(self):
        while not self.stopping.is_set():
            with self.lock, self.db:
                removed = self.db.execute("""
                    DELETE FROM uploads WHERE (slot,upload) = (
                        SELECT slot,upload FROM uploads WHERE version IS NULL AND started<=?
                        ORDER BY started LIMIT 1
                    ) AND version IS NULL
                """, (self.clock() - TTL,)).rowcount
            if not removed:
                break

    def close(self):
        self.stopping.set()
        if self.collector.is_alive():
            self.collector.join()
        with self.lock:
            self.db.close()

    def _check_approval(self, slot, issued):
        row = self.db.execute("SELECT removed FROM revocations WHERE slot=?", (slot,)).fetchone()
        if row and issued <= row[0]:
            raise Revoked()

    def _has_room(self, slot):
        # Count each slot once, reserving room to revoke every existing upload.
        # Never expire a tombstone to make room for a different client.
        if self.db.execute("""
            SELECT 1 FROM revocations WHERE slot=?
            UNION ALL SELECT 1 FROM uploads WHERE slot=? LIMIT 1
        """, (slot, slot)).fetchone():
            return True
        total = self.db.execute("""
            SELECT count(*) FROM (
                SELECT slot FROM revocations
                UNION SELECT slot FROM uploads WHERE publication IS NOT NULL
                UNION SELECT slot FROM uploads WHERE version IS NULL
            )
        """).fetchone()[0]
        return total < MAX_TRACKED_SLOTS

    def delete(self, slot, issued, removed):
        if not 0 < issued <= removed <= int(self.clock() * 1000) + MAX_CLOCK_SKEW_MS:
            return 400
        with self.lock, self.db:
            self.db.execute("BEGIN IMMEDIATE")
            prior = self.db.execute("SELECT removed FROM revocations WHERE slot=?", (slot,)).fetchone()
            if prior and removed <= prior[0]:
                return 204
            if not prior and not self._has_room(slot):
                return 429
            self.db.execute("INSERT OR REPLACE INTO revocations(slot,removed) VALUES(?,?)", (slot, removed))
            # CASCADE removes staged and published data in the same commit.
            self.db.execute("DELETE FROM uploads WHERE slot=? AND issued<=?", (slot, removed))
            return 204

    def get(self, slot, upload, index, issued=0):
        with self.lock, self.db:
            self.db.execute("BEGIN")
            self._check_approval(slot, issued)
            if upload is None:
                row = self.db.execute("""
                    SELECT publication FROM uploads WHERE slot=? AND publication IS NOT NULL
                """, (slot,)).fetchone()
            else:
                row = self.db.execute("""
                    SELECT data FROM pieces JOIN uploads USING(slot,upload)
                    WHERE slot=? AND upload=? AND idx=? AND publication IS NOT NULL
                """, (slot, upload, index)).fetchone()
        return row[0] if row else None

    def put_chunk(self, slot, upload, index, body, issued=0):
        if not 0 <= index < MAX_CHUNKS or not 0 < len(body) <= MAX_CHUNK:
            return 400
        with self.lock, self.db:
            # Serialize quota checks with writes even during a rolling restart.
            self.db.execute("BEGIN IMMEDIATE")
            self._check_approval(slot, issued)
            now = self.clock()
            current = self.db.execute("""
                SELECT version,started,issued FROM uploads WHERE slot=? AND upload=?
            """, (slot, upload)).fetchone()
            if current:
                if current[0] is not None or current[1] <= now - TTL or current[2] != issued:
                    return 409
                # Retry an interrupted HTTP response, never replace staged bytes.
                prior = self.db.execute("""
                    SELECT data=? FROM pieces WHERE slot=? AND upload=? AND idx=?
                """, (body, slot, upload, index)).fetchone()
                if prior:
                    if not prior[0]:
                        return 409
                    self.db.execute("UPDATE uploads SET last_activity=? WHERE slot=? AND upload=?",
                                    (now, slot, upload))
                    return 204
            count, used, local = self.db.execute("""
                SELECT count(*),coalesce(sum(size),0),coalesce(sum(slot=?),0)
                FROM uploads WHERE version IS NULL
            """, (slot,)).fetchone()
            stale = None
            if not current and local >= MAX_INCOMPLETE_PER_SLOT:
                stale = self.db.execute("""
                    SELECT upload,size FROM uploads
                    WHERE slot=? AND version IS NULL AND coalesce(last_activity,started)<=?
                    ORDER BY coalesce(last_activity,started),started,upload LIMIT 1
                """, (slot, now - IDLE_ON_SATURATION)).fetchone()
                if not stale:
                    return 429
                count -= 1
                used -= stale[1]
            if not current and (count >= MAX_INCOMPLETE or not self._has_room(slot)):
                return 429
            if used + len(body) > MAX_TEMPORARY:
                return 507
            if self.directory:
                # Uninstall can delete all releases in a slot together. Allow
                # for their rollback journal and pages moved by auto-vacuum.
                largest = self.db.execute("""
                    SELECT coalesce(max(total),0) FROM (
                        SELECT sum(size) + CASE WHEN slot=? THEN ? ELSE 0 END AS total
                        FROM uploads WHERE size>0 GROUP BY slot
                    )
                """, (slot, len(body))).fetchone()[0]
                reserved = 128 * MIB + 2 * max(largest, len(body))
                try:
                    if shutil.disk_usage(self.directory).free < reserved + len(body):
                        return 507
                except OSError:
                    return 503
            if not current:
                # Only discard the idle staging data if its replacement can
                # actually be stored. Deleting its chunks is part of this commit.
                if stale:
                    self.db.execute("DELETE FROM uploads WHERE slot=? AND upload=? AND version IS NULL",
                                    (slot, stale[0]))
                self.db.execute("""
                    INSERT INTO uploads(slot,upload,started,size,issued) VALUES(?,?,?,0,?)
                """, (slot, upload, now, issued))
            self.db.execute("INSERT INTO pieces VALUES(?,?,?,?)", (slot, upload, index, body))
            self.db.execute("UPDATE uploads SET size=size+?,last_activity=? WHERE slot=? AND upload=?",
                            (len(body), now, slot, upload))
            return 201

    def publish(self, slot, data, issued=0):
        upload, version = data["upload"], data["version"]
        with self.lock, self.db:
            self.db.execute("BEGIN IMMEDIATE")
            self._check_approval(slot, issued)
            prior = self.db.execute("""
                SELECT upload,version,size FROM uploads WHERE slot=? AND publication IS NOT NULL
            """, (slot,)).fetchone()
            if prior and version <= prior[1]:
                return 409
            staged = self.db.execute("""
                SELECT size FROM uploads WHERE slot=? AND upload=? AND issued=? AND version IS NULL AND started>?
            """, (slot, upload, issued, self.clock() - TTL)).fetchone()
            count, first, last = self.db.execute("""
                SELECT count(*),min(idx),max(idx) FROM pieces WHERE slot=? AND upload=?
            """, (slot, upload)).fetchone()
            if not staged or count != data["chunks"] or first != 0 or last != count - 1:
                return 409
            slots, used = self.db.execute("""
                SELECT count(*),coalesce(sum(size),0) FROM uploads WHERE publication IS NOT NULL
            """).fetchone()
            if not prior and slots >= MAX_SLOTS:
                return 429
            if used + staged[0] - (prior[2] if prior else 0) > MAX_PUBLISHED:
                return 507
            if prior:
                releases = self.db.execute("""
                    SELECT count(*) FROM uploads WHERE slot=? AND version IS NOT NULL
                """, (slot,)).fetchone()[0]
                if releases >= MAX_VERSIONS_PER_SLOT:
                    return 429
                self.db.execute("""
                    UPDATE uploads SET publication=NULL,size=0 WHERE slot=? AND upload=?
                """, (slot, prior[0]))
            publication = json.dumps(data, separators=(",", ":")).encode("ascii")
            self.db.execute("""
                UPDATE uploads SET version=?,publication=? WHERE slot=? AND upload=?
            """, (version, publication, slot, upload))
            # The pointer change and reclamation commit or roll back together.
            if prior:
                self.db.execute("DELETE FROM pieces WHERE slot=? AND upload=?", (slot, prior[0]))
            return 204 if prior else 201
