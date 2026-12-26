"""Encrypted family rosters and enrollment envelopes on the relay's SQLite connection."""

import hashlib
import hmac
import json
import re


ROUTE = re.compile(r"/v1/families/([0-9a-f]{32})(?:/(roster)|/joins/([0-9a-f]{32}))?")
AUTHORIZATION = re.compile(r"(FamillyParent|FamillyJoin) ([0-9a-f]{64})")
IDENTIFIER = re.compile(r"[0-9a-f]{32}")
HEX_TOKEN = re.compile(r"[0-9a-f]{64}")
OPAQUE = re.compile(r"[A-Za-z0-9_-]+")

MAX_FAMILIES = 1024
MAX_JOINS = 4096
MAX_FAMILY_JOINS = 64
MAX_PENDING = 16
MAX_ENVELOPE = 8192
MAX_ROSTER = 65536
MAX_JSON = 262144
JOIN_TTL = 7 * 86400
FAMILY_TTL = 365 * 86400


def _unique_fields(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate JSON field")
    return result


def decode(raw):
    data = json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_fields)
    if not isinstance(data, dict):
        raise ValueError("Expected a JSON object")
    return data


def _matches(pattern, value):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _opaque(value, limit):
    return isinstance(value, str) and len(value) <= limit and _matches(OPAQUE, value)


def _digest(token):
    return hashlib.sha256(bytes.fromhex(token)).digest()


class Registry:
    def __init__(self, db, lock, clock):
        self.db = db
        self.lock = lock
        self.clock = clock
        db.executescript("""
            CREATE TABLE IF NOT EXISTS families (
                id TEXT PRIMARY KEY, parent_digest BLOB NOT NULL, join_digest BLOB NOT NULL,
                public_key TEXT NOT NULL, public_key_tag TEXT NOT NULL, roster TEXT NOT NULL,
                version INTEGER NOT NULL DEFAULT 1, touched REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS family_age ON families(touched);
            CREATE TABLE IF NOT EXISTS family_joins (
                family TEXT REFERENCES families(id) ON DELETE CASCADE,
                id TEXT NOT NULL, payload TEXT NOT NULL, reply TEXT, touched REAL NOT NULL,
                PRIMARY KEY(family, id)
            );
            CREATE INDEX IF NOT EXISTS join_age ON family_joins(touched);
        """)

    def expire(self, now):
        # Caller holds the mailbox lock and the SQLite transaction.
        self.db.execute("DELETE FROM family_joins WHERE touched<=?", (now - JOIN_TTL,))
        self.db.execute("DELETE FROM families WHERE touched<=?", (now - FAMILY_TTL,))

    def handle(self, route, auth, data):
        """Return (status, JSON object or None). A GET always has data=None."""
        family, roster, applicant = route.groups()
        parent = auth[1] == "FamillyParent"
        if roster and data is None:
            return 405, None
        if (applicant and parent) or (not parent and not applicant and data is not None):
            return 403, None

        credential = _digest(auth[2])
        with self.lock, self.db:
            now = self.clock()
            self.expire(now)
            if data is not None and not roster and not applicant:
                return self._create(family, credential, data, now), None

            row = self.db.execute("""
                SELECT parent_digest, join_digest, public_key, public_key_tag, roster, version
                FROM families WHERE id=?
            """, (family,)).fetchone()
            if row is None:
                return 404, None
            if not hmac.compare_digest(row[0 if parent else 1], credential):
                return 401, None
            if applicant:
                return self._join(family, applicant, data, now)
            if roster:
                return self._update(family, row[5], data, now), None
            result = {"publicKey": row[2], "publicKeyTag": row[3]}
            if parent:
                self.db.execute("UPDATE families SET touched=? WHERE id=?", (now, family))
                result.update(roster=row[4], version=row[5], pending=[
                    {"id": key, "payload": payload}
                    for key, payload in self.db.execute("""
                        SELECT id, payload FROM family_joins
                        WHERE family=? AND reply IS NULL ORDER BY touched, id
                    """, (family,))
                ])
            return 200, result

    def _create(self, family, credential, data, now):
        # A parent restoring its encrypted copy must keep the original version.
        # It is authenticated with the roster and older versions are rejected.
        version = data.get("version", 1)
        if (data.keys() - {"version"} != {"joinToken", "publicKey", "publicKeyTag", "roster"}
                or type(version) is not int or not 1 <= version <= 2**31 - 1
                or not _matches(HEX_TOKEN, data["joinToken"])
                or not _matches(HEX_TOKEN, data["publicKeyTag"])
                or not _opaque(data["publicKey"], 43) or len(data["publicKey"]) != 43
                or not _opaque(data["roster"], MAX_ROSTER)):
            return 400
        join = _digest(data["joinToken"])
        if hmac.compare_digest(credential, join):
            return 400
        if self.db.execute("SELECT 1 FROM families WHERE id=?", (family,)).fetchone():
            return 409
        if self.db.execute("SELECT count(*) FROM families").fetchone()[0] >= MAX_FAMILIES:
            return 429
        self.db.execute("""
            INSERT INTO families(id,parent_digest,join_digest,public_key,public_key_tag,roster,version,touched)
            VALUES(?,?,?,?,?,?,?,?)
        """, (family, credential, join, data["publicKey"], data["publicKeyTag"], data["roster"], version, now))
        return 201

    def _join(self, family, applicant, data, now):
        row = self.db.execute(
            "SELECT payload, reply FROM family_joins WHERE family=? AND id=?", (family, applicant)
        ).fetchone()
        if data is None:
            return (200, {"reply": row[1]}) if row else (404, None)
        if data.keys() != {"payload"} or not _opaque(data["payload"], MAX_ENVELOPE):
            return 400, None
        if row:
            # A retransmission must never reopen an answered enrollment.
            return (204 if row[0] == data["payload"] else 409), None
        total, pending = self.db.execute(
            "SELECT count(*), count(*)-count(reply) FROM family_joins WHERE family=?", (family,)
        ).fetchone()
        if (total >= MAX_FAMILY_JOINS or pending >= MAX_PENDING
                or self.db.execute("SELECT count(*) FROM family_joins").fetchone()[0] >= MAX_JOINS):
            return 429, None
        self.db.execute("""
            INSERT INTO family_joins(family,id,payload,touched) VALUES(?,?,?,?)
        """, (family, applicant, data["payload"], now))
        return 204, None

    def _update(self, family, version, data, now):
        if (data.keys() != {"version", "roster", "decisions"}
                or type(data["version"]) is not int or data["version"] < 1
                or not _opaque(data["roster"], MAX_ROSTER)
                or not isinstance(data["decisions"], list) or len(data["decisions"]) > MAX_PENDING):
            return 400
        if data["version"] != version:
            return 409
        # Validate the entire batch before writing any reply or advancing the version.
        pending = {row[0] for row in self.db.execute(
            "SELECT id FROM family_joins WHERE family=? AND reply IS NULL", (family,)
        )}
        for item in data["decisions"]:
            if (not isinstance(item, dict) or item.keys() != {"id", "reply"}
                    or not _matches(IDENTIFIER, item["id"])
                    or not _opaque(item["reply"], MAX_ENVELOPE)):
                return 400
            if item["id"] not in pending:
                return 409
            pending.remove(item["id"])

        self.db.execute("""
            UPDATE families SET version=version+1, roster=?, touched=? WHERE id=?
        """, (data["roster"], now, family))
        self.db.executemany("""
            UPDATE family_joins SET reply=?, touched=? WHERE family=? AND id=?
        """, ((item["reply"], now, family, item["id"]) for item in data["decisions"]))
        return 204
