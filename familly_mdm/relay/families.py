"""Encrypted family rosters and enrollment envelopes on the relay's SQLite connection."""

import hashlib
import hmac
import json
import re
import secrets
import threading
from datetime import date, datetime, time, timedelta
from time import monotonic
from zoneinfo import ZoneInfo


ROUTE = re.compile(r"/v1/families/([0-9a-f]{32})(?:/(roster|apps|time-reset)|/joins/([0-9a-f]{32}))?")
APPS_ROUTE = "/v1/families/apps"
PROFILES_ROUTE = "/v1/families/profiles"
TIME_ROUTE = "/v1/families/time"
LIVE_TIME = re.compile(r"/v1/families/(?:([0-9a-f]{32})/)?time-live(?:/([0-9a-f]{64}))?")
LIVE_WAIT = 6
ZONE = ZoneInfo("Europe/Paris")
RESERVE_MS = 30_000
MAX_GRANT = 16384
APPS_AUTH = re.compile(r"FamillyApps ([0-9a-f]{64})")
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
MAX_CATALOG = 196608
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


def _valid_schedule(plan):
    if not isinstance(plan, dict) or not _matches(IDENTIFIER, plan.get("id")):
        return False
    fields = {"id", "school", "holiday", "mode"}
    if plan.get("mode") == "dates":
        fields.update({"from", "until"})
        try:
            if date.fromisoformat(plan.get("from")) > date.fromisoformat(plan.get("until")):
                return False
        except (ValueError, TypeError):
            return False
    elif plan.get("mode") not in ("school", "holiday"):
        return False
    return plan.keys() == fields and all(
        isinstance(plan[key], list) and len(plan[key]) == 7 and
        all(type(n) is int and 0 <= n <= 1440 for n in plan[key])
        for key in ("school", "holiday"))


def _valid_members(entries):
    if not isinstance(entries, dict) or len(entries) > 10 or not all(
        _matches(HEX_TOKEN, member) and isinstance(entry, dict)
        and entry.keys() - {"time"} == {"group", "grant"} and _matches(IDENTIFIER, entry["group"])
        and _opaque(entry["grant"], MAX_GRANT)
        and ("time" not in entry or _valid_schedule(entry["time"]))
        for member, entry in entries.items()
    ):
        return False
    plans = {}
    for item in entries.values():
        plan = item.get("time")
        if plans.setdefault(item["group"], plan) != plan:
            return False
    return True


def _today(plan, now):
    day = datetime.fromtimestamp(now, ZONE).date()
    holiday = plan["mode"] == "holiday" or (plan["mode"] == "dates" and
        date.fromisoformat(plan["from"]) <= day <= date.fromisoformat(plan["until"]))
    renewal = datetime.combine(day + timedelta(days=1), time.min, ZONE)
    return day.isoformat(), plan["holiday" if holiday else "school"][day.weekday()], int(renewal.timestamp()) * 1000


class Registry:
    def __init__(self, db, lock, clock):
        self.db = db
        self.lock = lock
        self.clock = clock
        self.time_changed = threading.Condition(lock)
        self.time_slots = threading.BoundedSemaphore(32)
        self.closed = False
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
            CREATE TABLE IF NOT EXISTS app_members (
                family TEXT REFERENCES families(id) ON DELETE CASCADE,
                member TEXT NOT NULL, cohort TEXT NOT NULL, grant TEXT NOT NULL, catalog TEXT,
                PRIMARY KEY(family, member)
            );
            CREATE INDEX IF NOT EXISTS app_member ON app_members(member);
            CREATE TABLE IF NOT EXISTS group_profiles (
                family TEXT REFERENCES families(id) ON DELETE CASCADE,
                cohort TEXT NOT NULL, version INTEGER NOT NULL, profiles TEXT NOT NULL,
                PRIMARY KEY(family, cohort)
            );
            CREATE TABLE IF NOT EXISTS time_plans (
                family TEXT REFERENCES families(id) ON DELETE CASCADE,
                member TEXT, plan TEXT NOT NULL, PRIMARY KEY(family,member)
            );
            CREATE TABLE IF NOT EXISTS time_spent (
                family TEXT REFERENCES families(id) ON DELETE CASCADE,
                child TEXT, day TEXT, charged INTEGER NOT NULL, PRIMARY KEY(family,child,day)
            );
            CREATE TABLE IF NOT EXISTS time_leases (
                family TEXT REFERENCES families(id) ON DELETE CASCADE,
                member TEXT, child TEXT, day TEXT, token TEXT, credit INTEGER NOT NULL,
                PRIMARY KEY(family,member)
            );
            CREATE TABLE IF NOT EXISTS time_activity (
                family TEXT, member TEXT, ends INTEGER NOT NULL,
                PRIMARY KEY(family,member),
                FOREIGN KEY(family,member) REFERENCES time_leases(family,member) ON DELETE CASCADE
            );
        """)

    def _members(self, family, entries):
        # Roster and access change in one transaction. Preserve an offline phone's
        # catalog when a tablet joins, never when the phone moves to another group.
        old = {(member, group): catalog for member, group, catalog in self.db.execute(
            "SELECT member,cohort,catalog FROM app_members WHERE family=?", (family,))}
        self.db.execute("DELETE FROM app_members WHERE family=?", (family,))
        self.db.executemany("""
            INSERT INTO app_members(family,member,cohort,grant,catalog) VALUES(?,?,?,?,?)
        """, ((family, member, item["group"], item["grant"], old.get((member, item["group"])))
              for member, item in entries.items()))
        # A new member inherits the list. A key rotation retires the old ciphertext.
        self.db.execute("""
            DELETE FROM group_profiles WHERE family=? AND cohort NOT IN
            (SELECT cohort FROM app_members WHERE family=?)
        """, (family, family))
        self.db.execute("DELETE FROM time_plans WHERE family=?", (family,))
        self.db.executemany("INSERT INTO time_plans VALUES(?,?,?)",
            ((family, member, json.dumps(item["time"])) for member, item in entries.items() if "time" in item))
        self.time_changed.notify_all()

    def _balance(self, family, plan, now):
        day, minutes, renewal = _today(plan, now)
        row = self.db.execute("SELECT charged FROM time_spent WHERE family=? AND child=? AND day=?",
                              (family, plan["id"], day)).fetchone()
        return day, minutes, renewal, row[0] if row else 0

    def _active(self, family, child, day, now):
        # Absolute expiry keeps the revision stable while the clock ticks.
        # Only the display uses these estimates. Never refund a lease here.
        return dict(self.db.execute("""
            SELECT l.member,a.ends FROM time_leases l JOIN time_activity a USING(family,member)
            JOIN time_plans p USING(family,member)
            WHERE l.family=? AND l.child=? AND l.day=? AND a.ends>?
              AND json_extract(p.plan,'$.id')=l.child ORDER BY l.member
        """, (family, child, day, int(now * 1000))))

    @staticmethod
    def _revision(*state):
        return hashlib.sha256(json.dumps(state, sort_keys=True).encode()).hexdigest()

    def _parent_time(self, family, credential, now):
        row = self.db.execute("SELECT parent_digest,version FROM families WHERE id=? AND touched>?",
                              (family, now - FAMILY_TTL)).fetchone()
        if not row:
            return 404, None
        if not hmac.compare_digest(row[0], credential):
            return 401, None
        budgets = {}
        for raw, in self.db.execute("SELECT DISTINCT plan FROM time_plans WHERE family=?", (family,)):
            plan = json.loads(raw)
            day, limit, renewal, charged = self._balance(family, plan, now)
            ends = self._active(family, plan["id"], day, now)
            budgets[plan["id"]] = {"minutes": limit, "charged": charged, "renewAt": renewal,
                                   "running": sorted(ends.values())}
        revision = self._revision(row[1], budgets)
        for budget in budgets.values():
            budget["running"] = [min(RESERVE_MS, end - int(now * 1000)) for end in budget["running"]]
        return 200, {"version": row[1], "revision": revision, "budgets": budgets}

    def _member_rows(self, member, now):
        return self.db.execute("""
            SELECT a.family,a.grant,p.plan,COALESCE(g.version,0)
            FROM app_members a JOIN families f ON a.family=f.id
            LEFT JOIN time_plans p ON p.member=a.member AND p.family=a.family
            LEFT JOIN group_profiles g ON g.family=a.family AND g.cohort=a.cohort
            WHERE a.member=? AND f.touched>? LIMIT 2
        """, (member, now - FAMILY_TTL)).fetchall()

    def _member_time(self, member, row, now):
        family, grant, raw, profiles = row
        if not raw:
            return self._revision(grant, profiles), []
        plan = json.loads(raw)
        day, limit, _, charged = self._balance(family, plan, now)
        active = self._active(family, plan["id"], day, now)
        active.pop(member, None)
        lease = self.db.execute("""
            SELECT 1 FROM time_leases WHERE family=? AND member=? AND child=? AND day=?
        """, (family, member, plan["id"], day)).fetchone()
        # A reset removes our lease. Renewing a peer's reservation must not
        # trigger a reciprocal renewal loop between two active devices.
        revision = self._revision(grant, profiles, day, bool(lease), list(active), charged < limit * 60000)
        return revision, [min(RESERVE_MS, end - int(now * 1000)) for end in active.values()]

    def watch_time(self, route, auth):
        family, previous = route.groups()
        if family and auth[1] != "FamillyParent":
            return 403, None
        credential = _digest(auth[2] if family else auth[1])
        deadline = monotonic() + LIVE_WAIT
        if not self.time_slots.acquire(blocking=False):
            return 429, None
        try:
            with self.time_changed:
                while not self.closed:
                    now = self.clock()
                    if family:
                        status, result = self._parent_time(family, credential, now)
                        if status != 200:
                            return status, None
                    else:
                        rows = self._member_rows(credential.hex(), now)
                        if len(rows) != 1:
                            return (409 if rows else 404), None
                        revision, _ = self._member_time(credential.hex(), rows[0], now)
                        result = {"revision": revision}
                    delay = deadline - monotonic()
                    if previous != result["revision"] or delay <= 0:
                        return 200, result
                    # Check and wait under the same lock as the SQLite writes.
                    self.time_changed.wait(delay)
                return 503, None
        finally:
            self.time_slots.release()

    def _reset_time(self, family, version, data, now):
        if (data.keys() != {"version", "child", "renewAt"} or type(data["version"]) is not int
                or not _matches(IDENTIFIER, data["child"]) or type(data["renewAt"]) is not int):
            return 400
        if data["version"] != version:
            return 409
        for raw, in self.db.execute("SELECT plan FROM time_plans WHERE family=?", (family,)):
            plan = json.loads(raw)
            if plan["id"] != data["child"]:
                continue
            day, _, renewal = _today(plan, now)
            if data["renewAt"] != renewal:
                return 409
            # Old leases must never refund credit against the replenished allowance.
            scope = (family, plan["id"], day)
            self.db.execute("DELETE FROM time_leases WHERE family=? AND child=? AND day=?", scope)
            self.db.execute("DELETE FROM time_spent WHERE family=? AND child=? AND day=?", scope)
            self.time_changed.notify_all()
            return 204
        return 409

    def screen_time(self, auth, data):
        # A device can return only the unused part of its last reservation.
        # Charge before replying, so simultaneous use, a crash or a lost
        # connection can never grant the same seconds to two screens.
        if data is None:
            return 405, None
        if (data.keys() != {"active", "lease", "unused"} or type(data["active"]) is not bool
                or type(data["unused"]) is not int or not 0 <= data["unused"] <= RESERVE_MS
                or (data["lease"] != "" and not _matches(IDENTIFIER, data["lease"]))):
            return 400, None
        member = _digest(auth[1]).hex()
        with self.lock, self.db:
            now = self.clock()
            rows = self._member_rows(member, now)
            if len(rows) > 1:
                return 409, None
            if not rows:
                return 200, {"assigned": 0}
            family, grant, raw, profiles = rows[0]
            if not raw:
                return 200, {"grant": grant, "watch": self._revision(grant, profiles),
                             "profileVersion": profiles}
            plan = json.loads(raw)
            child = plan["id"]
            day, minutes, renewal, charged = self._balance(family, plan, now)
            previous = self.db.execute("""
                SELECT credit FROM time_leases WHERE family=? AND member=? AND child=? AND day=? AND token=?
            """, (family, member, child, day, data["lease"])).fetchone()
            if previous:
                charged -= min(previous[0], data["unused"])
            remaining = max(0, minutes * 60_000 - charged)
            credit = min(remaining, RESERVE_MS, renewal - int(now * 1000)) if data["active"] else 0
            token = secrets.token_hex(16)
            self.db.execute("INSERT OR REPLACE INTO time_spent VALUES(?,?,?,?)",
                            (family, child, day, charged + credit))
            self.db.execute("INSERT OR REPLACE INTO time_leases VALUES(?,?,?,?,?,?)",
                            (family, member, child, day, token, credit))
            if credit:
                self.db.execute("INSERT INTO time_activity VALUES(?,?,?)",
                                (family, member, int(now * 1000) + credit))
            revision, peers = self._member_time(member, rows[0], now)
            self.time_changed.notify_all()
            return 200, {"grant": grant, "id": child, "lease": token, "credit": credit,
                         "watch": revision, "peers": peers, "profileVersion": profiles,
                         "remaining": remaining, "minutes": minutes, "renewAt": renewal}

    def apps(self, auth, data, *, profiles=False):
        member = _digest(auth[1]).hex()
        with self.lock, self.db:
            self.expire(self.clock())
            rows = self.db.execute(
                "SELECT family,cohort,grant FROM app_members WHERE member=? LIMIT 2", (member,)
            ).fetchall()
            if not rows:
                return 404, None
            if len(rows) != 1:
                return 409, None
            family, group, grant = rows[0]
            if profiles:
                return self._profiles(family, group, grant, data)
            if data is not None:
                if (data.keys() != {"grant", "catalog"} or not _opaque(data["grant"], MAX_GRANT)
                        or not _opaque(data["catalog"], MAX_CATALOG)):
                    return 400, None
                if not hmac.compare_digest(data["grant"], grant):
                    return 409, None
                self.db.execute("UPDATE app_members SET catalog=? WHERE family=? AND member=?",
                                (data["catalog"], family, member))
                return 204, None
            catalogs = dict(self.db.execute("""
                SELECT member,catalog FROM app_members WHERE family=? AND cohort=? AND catalog IS NOT NULL
            """, (family, group)))
            return 200, {"grant": grant, "catalogs": catalogs}

    def _profiles(self, family, group, grant, data):
        # A single encrypted list per cohort. Check membership and compare the
        # base version under the same lock as roster changes and other writes.
        row = self.db.execute("SELECT version,profiles FROM group_profiles WHERE family=? AND cohort=?",
                              (family, group)).fetchone()
        version = row[0] if row else 0
        if data is None:
            result = {"grant": grant, "version": version}
            if row:
                result["profiles"] = row[1]
            return 200, result
        if (data.keys() != {"grant", "version", "profiles"} or type(data["version"]) is not int
                or data["version"] < 0 or not _opaque(data["grant"], MAX_GRANT)
                or not _opaque(data["profiles"], MAX_CATALOG)):
            return 400, None
        if not hmac.compare_digest(data["grant"], grant) or version != data["version"]:
            return 409, None
        self.db.execute("INSERT OR REPLACE INTO group_profiles VALUES(?,?,?,?)",
                        (family, group, version + 1, data["profiles"]))
        self.time_changed.notify_all()
        return 204, None

    def expire(self, now):
        # Caller holds the mailbox lock and the SQLite transaction.
        self.db.execute("DELETE FROM family_joins WHERE touched<=?", (now - JOIN_TTL,))
        self.db.execute("DELETE FROM families WHERE touched<=?", (now - FAMILY_TTL,))
        cutoff = datetime.fromtimestamp(now, ZONE).date().isoformat()
        self.db.execute("DELETE FROM time_spent WHERE day<?", (cutoff,))
        self.db.execute("DELETE FROM time_leases WHERE day<?", (cutoff,))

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
            if roster == "time-reset":
                return self._reset_time(family, row[5], data, now), None
            if roster == "apps":
                # Upgrade a registry created before catalog support without rewriting
                # the roster or acting on an outdated local copy.
                if (data.keys() != {"version", "appSync"} or type(data["version"]) is not int
                        or not _valid_members(data["appSync"])):
                    return 400, None
                if data["version"] != row[5]:
                    return 409, None
                self._members(family, data["appSync"])
                return 204, None
            if roster:
                return self._update(family, row[5], data, now), None
            result = {"publicKey": row[2], "publicKeyTag": row[3]}
            if parent:
                self.db.execute("UPDATE families SET touched=? WHERE id=?", (now, family))
                result["appSync"] = bool(self.db.execute(
                    "SELECT 1 FROM app_members WHERE family=? LIMIT 1", (family,)).fetchone())
                for raw, in self.db.execute("SELECT DISTINCT plan FROM time_plans WHERE family=?", (family,)):
                    plan = json.loads(raw)
                    _, limit, renewal, charged = self._balance(family, plan, now)
                    result.setdefault("budgets", {})[plan["id"]] = {
                        "minutes": limit, "charged": charged, "renewAt": renewal}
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
        if (data.keys() - {"version", "appSync"} != {"joinToken", "publicKey", "publicKeyTag", "roster"}
                or not _valid_members(data.get("appSync", {}))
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
        self._members(family, data.get("appSync", {}))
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
        if (data.keys() - {"appSync"} != {"version", "roster", "decisions"}
                or not _valid_members(data.get("appSync", {}))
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
        self._members(family, data.get("appSync", {}))
        return 204
