"""Authenticated, durable delivery of opted-in Managed Google Play approvals."""

import hashlib
import hmac
import json
import re
import sys
import threading
from dataclasses import dataclass

from android_management import AndroidManagement, ManagementError, policy_target


PACKAGE = re.compile(r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+")
RESERVED = {"org.familly.mdm", "com.google.android.apps.work.clouddpc", "com.android.vending"}
ROUTE = re.compile(r"/v1/([0-9a-f]{32})/managed-play/([0-9a-f]{32})")
LIFETIME = 7 * 86400


@dataclass(frozen=True)
class Binding:
    device: str
    policy: str
    key: bytes

    @property
    def fingerprint(self):
        return hmac.digest(self.key, (self.device + "\n" + self.policy).encode(), "sha256")


def _unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError()
    return result


def load_bindings(path):
    bindings = {}
    devices, policies, keys = set(), set(), set()
    try:
        with open(path, encoding="utf-8") as source:
            data = json.load(source, object_pairs_hook=_unique)
        if not isinstance(data, dict) or not data:
            raise ValueError()
        for channel, row in data.items():
            if not re.fullmatch("[0-9a-f]{32}", channel) or not isinstance(row, dict) or set(row) != {
                "device", "policy", "approvalKey"
            }:
                raise ValueError()
            device, policy, key = row["device"], row["policy"], row["approvalKey"]
            match = re.fullmatch(r"(enterprises/[A-Za-z0-9_-]+)/devices/[A-Za-z0-9_-]+", device)
            if (not match or not re.fullmatch(match[1] + r"/policies/[A-Za-z0-9_-]+", policy)
                    or policy.endswith("/default") or not re.fullmatch("[0-9a-f]{64}", key)
                    or device in devices or policy in policies or key in keys):
                raise ValueError()
            devices.add(device)
            policies.add(policy)
            keys.add(key)
            bindings[channel] = Binding(device, policy, bytes.fromhex(key))
    except (TypeError, ValueError, OSError, RecursionError):
        raise ValueError("Fichier FAMILLY_MANAGED_PLAY_FILE inaccessible ou invalide.") from None
    return bindings


def configured(path, database):
    if not path:
        return None
    if not database or database == ":memory:":
        raise ValueError("Managed Google Play nécessite une base FAMILLY_RELAY_DB persistante.")
    try:
        return ManagedPlay(load_bindings(path), AndroidManagement())
    except ManagementError:
        raise ValueError("Identifiants Google indisponibles pour Managed Google Play.") from None


class Rejected(Exception):
    pass


class ManagedPlay:
    def __init__(self, bindings, client):
        self.bindings = bindings
        self.client = client
        self.wake = threading.Event()
        self.stopping = False
        self.thread = threading.Thread(target=self._run, daemon=True)

    def attach(self, boxes):
        self.boxes = boxes
        # Keep the first decision even after mailbox pressure evicts its envelope.
        # Clear the plaintext package as soon as the job reaches a terminal state.
        boxes.db.executescript("""
            CREATE TABLE IF NOT EXISTS play_decisions (
                channel TEXT NOT NULL, id TEXT NOT NULL, digest BLOB NOT NULL,
                target BLOB, package TEXT, state TEXT NOT NULL, due REAL,
                attempts INTEGER NOT NULL DEFAULT 0, expires REAL NOT NULL,
                PRIMARY KEY(channel,id)
            );
            CREATE INDEX IF NOT EXISTS play_due ON play_decisions(state,due);
        """)

    def verify(self, channel, identifier, headers, answer):
        binding = self.bindings.get(channel)
        if binding is None:
            raise Rejected(403)

        def field(name):
            values = headers.get_all("X-Familly-" + name, [])
            if len(values) != 1 or not values[0].isascii():
                raise Rejected(400)
            return values[0]

        package, issued, proof = field("Package"), field("Issued"), field("Proof")
        if (len(package) > 255 or not PACKAGE.fullmatch(package) or package in RESERVED
                or not re.fullmatch("[0-9]{13}", issued) or not re.fullmatch("[0-9a-f]{64}", proof)
                or not re.fullmatch(r"F1\." + channel + r"\.[A-Za-z0-9_-]{38,}", answer)):
            raise Rejected(400)
        now = self.boxes.clock()
        if not now - LIFETIME < int(issued) / 1000 <= now + 300:
            raise Rejected(403)
        # The parent signs the target delivered to the child by Android Device
        # Policy. Swapping two device/policy pairs in the file must fail closed.
        # A companion device has no local request. Only an explicit group
        # signature for its own policy can authorize this kind of delivery.
        # v2 authorizes availability only. A relay that forces installation
        # (v1) must reject these approvals, even during a rolling upgrade.
        for purpose in ("managed-play/v2", "managed-play/group/v2"):
            payload = "\n".join((purpose, channel, identifier, policy_target(binding.policy),
                                 package, issued, answer))
            if hmac.compare_digest(hmac.digest(binding.key, payload.encode(), "sha256").hex(), proof):
                return package, proof, int(issued) / 1000, purpose == "managed-play/group/v2"
        raise Rejected(403)

    def record(self, channel, identifier, answer, prior, approval, now):
        """Called inside the same transaction as the encrypted answer."""
        db = self.boxes.db
        binding = self.bindings[channel]
        digest = hashlib.sha256(answer.encode()).digest() if not approval else bytes.fromhex(approval[1])
        previous = db.execute(
            "SELECT digest,target FROM play_decisions WHERE channel=? AND id=?", (channel, identifier)
        ).fetchone()
        target = binding.fingerprint if approval else None
        if previous:
            if previous != (digest, target):
                raise Rejected(409)
            return
        if prior:
            if approval or prior[0] != answer:
                raise Rejected(409)
            return
        if approval:
            requested = db.execute("SELECT 1 FROM messages WHERE box=? AND id=?",
                                   (channel + "/requests", identifier)).fetchone()
            if approval[3] and requested:
                raise Rejected(409)
            if not approval[3] and not requested:
                raise Rejected(422)
        if db.execute("SELECT count(*) FROM play_decisions").fetchone()[0] >= 16384:
            raise Rejected(503)
        db.execute("""
            INSERT INTO play_decisions(channel,id,digest,target,package,state,due,expires)
            VALUES(?,?,?,?,?,?,?,?)
        """, (channel, identifier, digest, target, approval[0] if approval else None,
              "queued" if approval else "ordinary", now, max(now, approval[2] if approval else now) + LIFETIME))

    def status(self, channel, identifier):
        with self.boxes.lock:
            row = self.boxes.db.execute("""
                SELECT state FROM play_decisions WHERE channel=? AND id=? AND target IS NOT NULL AND expires>?
            """, (channel, identifier, self.boxes.clock())).fetchone()
        return row[0] if row else None

    def deliver_one(self):
        boxes = self.boxes
        with boxes.lock:
            now = boxes.clock()
            job = boxes.db.execute("""
                SELECT channel,id,target,package,attempts FROM play_decisions
                WHERE state='queued' AND due<=? AND expires>? ORDER BY due LIMIT 1
            """, (now, now)).fetchone()
        if not job:
            return False
        channel, identifier, target, package, attempts = job
        binding = self.bindings.get(channel)
        state = "applied"
        try:
            if not binding or binding.fingerprint != target:
                raise ManagementError("binding_changed")
            # Only one writer. No network calls under the mailbox lock.
            self.client.allow_install(binding.device, binding.policy, package)
        except ManagementError as error:
            state = "queued" if error.retryable and attempts < 12 else "failed"
            print("Managed Google Play", state, error.code, file=sys.stderr)
        with boxes.lock, boxes.db:
            boxes.db.execute("""
                UPDATE play_decisions SET state=?,package=?,attempts=attempts+1,due=?
                WHERE channel=? AND id=? AND target=? AND state='queued'
            """, (state, package if state == "queued" else None,
                  boxes.clock() + min(3600, 5 * 2 ** attempts), channel, identifier, target))
        return True

    def _run(self):
        while not self.stopping:
            self.wake.clear()
            try:
                if self.deliver_one():
                    continue
            except Exception:
                print("Traitement Managed Google Play interrompu, nouvel essai prévu.", file=sys.stderr)
            self.wake.wait(5)

    def stop(self):
        self.stopping = True
        self.wake.set()
        if self.thread.is_alive():
            self.thread.join()
