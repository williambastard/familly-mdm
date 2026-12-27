"""Short-lived, opaque messages between paired phones. Run behind an HTTPS proxy."""

import hmac
import hashlib
import json
import os
import random
import re
import sqlite3
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import apk_archive
import families
import managed_play
import push

try:
    import redis
    from redis.backoff import NoBackoff
    from redis.retry import Retry
except ImportError:
    redis = None


MAX_BYTES = 8192
MAX_PER_BOX = 32
MAX_TOTAL = 2048
ANSWER_WAIT_SECONDS = 20
DEFAULT_WAIT_SECONDS = 5
MAX_WAIT_SECONDS = 30
TTL = 7 * 24 * 60 * 60
ROUTE = re.compile(r"/v1/([0-9a-f]{32})/(requests|answers|push)(?:/([0-9a-f]{32}))?")
SUBSCRIBE = re.compile(r"/v1/([0-9a-f]{32})/pub/sub/(requests|answers)")
ETAG = re.compile(r'"[0-9a-f]{64}"')
INSTALLATION_ID = re.compile(r"[0-9a-f]{12}4[0-9a-f]{3}[89ab][0-9a-f]{15}")
# These fixed IDs carry inventory, settings, access and screen-sharing replies.
REPORTS = {"00000000000000000000000000000001", "00000000000000000000000000000002",
           "ac000000000000000000000000000001", "5c000000000000000000000000000001"}

SCREEN_ROUTE = re.compile(r"/v1/([0-9a-f]{32})/screen(/viewer)?")
SCREEN_TYPE = "application/octet-stream"
MIN_FRAME_BYTES = 37
MAX_FRAME_BYTES = 262144
MAX_SCREENS = 32
MAX_SCREEN_TRANSFERS = 8
FRAME_TTL = 5
VIEWER_TTL = 4
# Both phone clients have a three-second read timeout. Leave room for the network.
SCREEN_WAIT = 1.5

MAX_DEVICES = 8
MAX_SUBSCRIPTIONS = 1024
SUBSCRIPTION_TTL = 90 * 24 * 60 * 60


class ScreenFrames:
    """Keep only the latest opaque frame per channel, separate from SQLite and push."""

    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.lock = threading.Lock()
        self.frames = {}
        self.uploads = {}
        self.viewers = {}
        self.waiting_publishers = {}
        self.waiting_readers = {}
        self.reader_count = 0
        self.waiters = {}
        self.transfers = threading.BoundedSemaphore(MAX_SCREEN_TRANSFERS)

    @staticmethod
    def tag(body):
        return '"' + hashlib.sha256(body).hexdigest() + '"'

    def _expire(self, now):
        for channel, (deadline, _) in list(self.frames.items()):
            if deadline <= now:
                del self.frames[channel]
        for channel, deadline in list(self.viewers.items()):
            if deadline <= now:
                del self.viewers[channel]

    def expire(self):
        with self.lock:
            self._expire(self.clock())

    def _wait(self, pending, channel):
        # Called under the same lock as the check and notification. A DELETE
        # removes this particular wait, even if a new share starts immediately.
        changed = pending.setdefault(channel, threading.Condition(self.lock))
        self.waiters[changed] = self.waiters.get(changed, 0) + 1
        try:
            timeout = min(SCREEN_WAIT, 1.0) if pending is self.waiting_readers else SCREEN_WAIT
            changed.wait(timeout=timeout)
            return pending.get(channel) is changed
        finally:
            self.waiters[changed] -= 1
            if not self.waiters[changed]:
                del self.waiters[changed]
                if pending.get(channel) is changed:
                    del pending[channel]

    def receive(self, channel, stream, size):
        # A DELETE or a newer upload invalidates a slow PUT without blocking other clients.
        ticket = object()
        with self.lock:
            self.uploads[channel] = ticket
        try:
            body = stream.read(size)
            if len(body) != size:
                return 400
            with self.lock:
                if self.uploads.get(channel) is not ticket:
                    return 204
                now = self.clock()
                self._expire(now)
                if channel not in self.frames and len(self.frames) >= MAX_SCREENS:
                    return 429
                self.frames[channel] = (now + FRAME_TTL, body)
                reader = self.waiting_readers.get(channel)
                if reader is not None:
                    reader.notify_all()
                return 204
        finally:
            with self.lock:
                if self.uploads.get(channel) is ticket:
                    del self.uploads[channel]

    def get(self, channel, previous=None, live=False):
        with self.lock:
            now = self.clock()
            self._expire(now)
            # Only a frame read counts, including a parent waiting for the first image.
            if channel not in self.viewers and len(self.viewers) >= MAX_SCREENS:
                return None
            self.viewers[channel] = now + VIEWER_TTL
            publisher = self.waiting_publishers.get(channel)
            if publisher is not None:
                publisher.notify()
            frame = self.frames.get(channel)
            # A conditional read waits for a new frame, never for a deleted one.
            # Legacy clients only wait if the publisher is already listening.
            first = not frame and not previous and (live or publisher is not None)
            same = frame and previous and self.tag(frame[1]) == previous
            # Leave half the transfer slots for uploads, even with several viewers.
            if ((first or same) and self.reader_count < MAX_SCREEN_TRANSFERS // 2 and
                    len(self.waiting_readers) < MAX_SCREEN_TRANSFERS // 2):
                self.reader_count += 1
                try:
                    if not self._wait(self.waiting_readers, channel):
                        return b""
                    self._expire(self.clock())
                finally:
                    self.reader_count -= 1
            frame = self.frames.get(channel)
            return frame[1] if frame else b""

    def has_viewer(self, channel):
        with self.lock:
            self._expire(self.clock())
            if (channel not in self.viewers and channel not in self.waiting_publishers and
                    len(self.waiting_publishers) < MAX_SCREENS):
                if not self._wait(self.waiting_publishers, channel):
                    return False
                self._expire(self.clock())
            return channel in self.viewers

    def delete(self, channel):
        with self.lock:
            self.uploads.pop(channel, None)
            self.frames.pop(channel, None)
            self.viewers.pop(channel, None)
            for pending in (self.waiting_publishers, self.waiting_readers):
                changed = pending.pop(channel, None)
                if changed is not None:
                    changed.notify_all()


class Mailboxes:
    """Write the envelope and its notification jobs atomically, on a single relay."""

    def __init__(self, clock=time.time, database=":memory:", notifier=None, managed=None):
        self.clock = clock
        self.managed = managed
        self.notifier = notifier
        self.lock = threading.Lock()
        self.changed = threading.Condition(self.lock)
        self.wait_slots = threading.BoundedSemaphore(32)
        self.closed = False
        self.db = sqlite3.connect(database, check_same_thread=False)
        self.db.executescript("""
            PRAGMA foreign_keys = ON;
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS messages (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                box TEXT, id TEXT, body TEXT, written REAL, position INTEGER,
                UNIQUE(box, id)
            );
            CREATE INDEX IF NOT EXISTS recent ON messages(position);
            CREATE TABLE IF NOT EXISTS devices (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                channel TEXT, id TEXT, provider TEXT, token TEXT, touched REAL,
                UNIQUE(channel, id), UNIQUE(channel, provider, token)
            );
            CREATE TABLE IF NOT EXISTS jobs (
                message INTEGER REFERENCES messages(seq) ON DELETE CASCADE,
                device INTEGER REFERENCES devices(seq) ON DELETE CASCADE,
                due REAL, expires REAL, attempts INTEGER DEFAULT 0,
                PRIMARY KEY(message, device)
            );
            CREATE INDEX IF NOT EXISTS next_job ON jobs(due);
            CREATE TABLE IF NOT EXISTS poll_alerts (
                device INTEGER PRIMARY KEY REFERENCES devices(seq) ON DELETE CASCADE,
                pending INTEGER NOT NULL, expires REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS channel_auth (
                channel TEXT PRIMARY KEY, credential BLOB NOT NULL, touched REAL NOT NULL
            );
        """)
        self.position = self.db.execute("SELECT COALESCE(MAX(position),0) FROM messages").fetchone()[0]
        self.families = families.Registry(self.db, self.lock, self.clock)
        if managed:
            managed.attach(self)

    def authorize(self, channel, header):
        match = re.fullmatch(r"Familly ([0-9a-f]{64})", header)
        if not match:
            return False
        credential = hashlib.sha256(bytes.fromhex(match[1])).digest()
        now = self.clock()
        with self.lock, self.db:
            row = self.db.execute(
                "SELECT credential FROM channel_auth WHERE channel=?", (channel,)
            ).fetchone()
            if row is not None:
                if not hmac.compare_digest(row[0], credential):
                    return False
                self.db.execute("UPDATE channel_auth SET touched=? WHERE channel=?", (now, channel))
                return True
            self.db.execute("DELETE FROM channel_auth WHERE touched<=?", (now - SUBSCRIPTION_TTL,))
            if self.db.execute("SELECT count(*) FROM channel_auth").fetchone()[0] >= MAX_SUBSCRIPTIONS:
                return False
            self.db.execute(
                "INSERT INTO channel_auth(channel,credential,touched) VALUES(?,?,?)",
                (channel, credential, now),
            )
            return True

    def _expire(self, now):
        if self.managed:
            self.db.execute("DELETE FROM play_decisions WHERE expires<=?", (now,))
        self.db.execute("DELETE FROM messages WHERE written <= ?", (now - TTL,))
        self.db.execute("DELETE FROM devices WHERE touched <= ?", (now - SUBSCRIPTION_TTL,))
        self.db.execute("DELETE FROM jobs WHERE expires <= ?", (now,))
        self.db.execute("DELETE FROM poll_alerts WHERE expires <= ?", (now,))

    def expire(self):
        with self.lock, self.db:
            now = self.clock()
            self._expire(now)
            self.families.expire(now)

    def register(self, channel, device, body, providers):
        with self.lock, self.db:
            if body == "off":
                self.db.execute("DELETE FROM devices WHERE channel=? AND id=?", (channel, device))
                return 204
            if body == "redis:poll":
                # Keep the original protocol and existing device registrations.
                provider, token = "redis", device
            elif not push.REGISTRATION.fullmatch(body):
                return 400
            else:
                provider, token = body.split(":", 1)
            if provider != "redis" and provider not in providers:
                return 503
            if provider.startswith("apns"):
                token = token.lower()
            now = self.clock()
            self._expire(now)
            existing = self.db.execute(
                "SELECT 1 FROM devices WHERE channel=? AND (id=? OR (provider=? AND token=?))",
                (channel, device, provider, token),
            ).fetchone()
            if not existing:
                count = self.db.execute(
                    "SELECT count(*) FROM devices WHERE channel=?", (channel,)
                ).fetchone()[0]
                total = self.db.execute("SELECT count(*) FROM devices").fetchone()[0]
                if count >= MAX_DEVICES or total >= MAX_SUBSCRIPTIONS:
                    return 429
            # A token registered again after a reinstall must not produce duplicate alerts.
            self.db.execute(
                "DELETE FROM devices WHERE channel=? AND "
                "((id<>? AND provider=? AND token=?) OR (id=? AND provider<>?))",
                (channel, device, provider, token, device, provider),
            )
            self.db.execute("""
                INSERT INTO devices(channel, id, provider, token, touched) VALUES(?,?,?,?,?)
                ON CONFLICT(channel,id) DO UPDATE SET provider=excluded.provider,
                    token=excluded.token, touched=excluded.touched
            """, (channel, device, provider, token, now))
            return 204

    def _store(self, box, message_id, text, approval=None):
        with self.lock, self.db:
            now = self.clock()
            self._expire(now)
            channel, _, direction = box.partition("/")
            if direction == "answers" and INSTALLATION_ID.fullmatch(message_id):
                # Two parents can answer concurrently. Only the original envelope
                # can be retried, without extending its retention or changing order.
                prior = self.db.execute(
                    "SELECT body FROM messages WHERE box=? AND id=?", (box, message_id)
                ).fetchone()
                if self.managed and channel in self.managed.bindings:
                    self.managed.record(channel, message_id, text, prior, approval, now)
                if prior:
                    return prior[0] == text
            self.position += 1
            # Waiters cannot read until this transaction releases the lock. Wake
            # for replacements too, since an earlier envelope can be invalid.
            self.changed.notify_all()
            changed = self.db.execute(
                "UPDATE messages SET body=?, written=?, position=? WHERE box=? AND id=?",
                (text, now, self.position, box, message_id),
            )
            if changed.rowcount:
                return True  # Replacements wake subscribers without another installation alert.
            seq = self.db.execute(
                "INSERT INTO messages(box,id,body,written,position) VALUES(?,?,?,?,?)",
                (box, message_id, text, now, self.position),
            ).lastrowid
            if direction == "requests" and message_id not in REPORTS:
                unanswered = self.db.execute(
                    "SELECT 1 FROM messages WHERE box=? AND id=?",
                    (channel + "/answers", message_id),
                ).fetchone() is None
                if unanswered:
                    # The former Redis lists only contained the marker "request".
                    # Commit each bounded per-device count with the encrypted request.
                    self.db.execute("""
                        INSERT INTO poll_alerts(device, pending, expires)
                        SELECT seq,1,? FROM devices WHERE channel=? AND provider='redis'
                        ON CONFLICT(device) DO UPDATE SET
                            pending=min(pending+1,?), expires=excluded.expires
                    """, (now + TTL, channel, MAX_PER_BOX))
                    self.db.execute("""
                        INSERT INTO jobs(message, device, due, expires)
                        SELECT ?,seq,?,? FROM devices WHERE channel=? AND provider<>'redis'
                    """, (seq, now, now + 3600, channel))
            elif direction == "answers":
                self.db.execute("""
                    DELETE FROM jobs WHERE message IN
                    (SELECT seq FROM messages WHERE box=? AND id=?)
                """, (channel + "/requests", message_id))
            self.db.execute("""
                DELETE FROM messages WHERE seq IN
                (SELECT seq FROM messages WHERE box=? ORDER BY position DESC LIMIT -1 OFFSET ?)
            """, (box, MAX_PER_BOX))
            self.db.execute("""
                DELETE FROM messages WHERE seq IN
                (SELECT seq FROM messages ORDER BY position DESC LIMIT -1 OFFSET ?)
            """, (MAX_TOTAL,))
            return True

    def put(self, box, message_id, text, approval=None):
        try:
            stored = self._store(box, message_id, text, approval)
        except managed_play.Rejected as error:
            return error.args[0]
        if not stored:
            return 409
        if approval:
            self.managed.wake.set()
        # A Redis outage must not roll back a request or hold the SQLite lock.
        if self.notifier is None:
            return 204
        channel, _, direction = box.partition("/")
        try:
            self.notifier.publish("familly:sync:" + box, "changed")
            if direction == "answers" and INSTALLATION_ID.fullmatch(message_id):
                self.notifier.publish("familly:sync:" + channel + "/requests", "changed")
        except Exception:
            print("Publication Redis indisponible, message enregistré.", file=sys.stderr)
        return 204

    def get(self, box):
        with self.lock, self.db:
            self._expire(self.clock())
            return self._messages(box)

    def _messages(self, box):
        return [row[0] for row in self.db.execute(
            "SELECT body FROM messages WHERE box=? ORDER BY position DESC", (box,)
        )]

    def _snapshot(self, box):
        with self.db:
            self._expire(self.clock())
            body = json.dumps(self._messages(box)).encode("ascii")
            digest = hashlib.sha256(body)
            if box.endswith("/requests"):
                # A decision changes the pending state on every parent. Preserve
                # all request envelopes so clients can authenticate the answer.
                for (key,) in self.db.execute("""
                    SELECT r.id FROM messages r JOIN messages a ON r.id=a.id
                    WHERE r.box=? AND a.box=? ORDER BY r.id
                """, (box, box.partition("/")[0] + "/answers")):
                    if INSTALLATION_ID.fullmatch(key):
                        digest.update(key.encode("ascii"))
        return body, '"' + digest.hexdigest() + '"'

    def snapshot(self, box):
        with self.lock:
            return self._snapshot(box)

    def wait_for_change(self, box, previous, seconds):
        deadline = time.monotonic() + seconds
        if not self.wait_slots.acquire(blocking=False):
            return 429, b"", None
        try:
            if self.notifier is not None and previous:
                try:
                    with self.notifier.pubsub() as subscription:
                        subscription.subscribe("familly:sync:" + box)
                        # Check SQLite after SUBSCRIBE is acknowledged. A PUT before
                        # the acknowledgement is then visible even if its signal was lost.
                        ack = subscription.get_message(timeout=1)
                        if ack and ack["type"] == "subscribe":
                            while True:
                                with self.lock:
                                    if self.closed:
                                        return 503, b"", None
                                    body, tag = self._snapshot(box)
                                if previous != tag:
                                    return 200, body, tag
                                remaining = deadline - time.monotonic()
                                if remaining <= 0:
                                    return 304, b"", tag
                                subscription.get_message(timeout=remaining)
                except Exception:
                    # The single relay can still wake its local subscribers.
                    pass
            with self.changed:
                while not self.closed:
                    body, tag = self._snapshot(box)
                    if previous != tag:
                        return 200, body, tag
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        return 304, b"", tag
                    # Atomically release the lock while waiting for the next PUT.
                    self.changed.wait(remaining)
                return 503, b"", None
        finally:
            self.wait_slots.release()

    def close(self):
        with self.changed:
            self.closed = True
            self.changed.notify_all()
            self.families.closed = True
            self.families.time_changed.notify_all()
            self.db.close()

    def poll(self, channel, device):
        with self.lock, self.db:
            consumed = self.db.execute("""
                UPDATE poll_alerts SET pending=pending-1
                WHERE pending>0 AND expires>? AND device=(
                    SELECT seq FROM devices WHERE channel=? AND id=? AND provider='redis'
                )
            """, (self.clock(), channel, device))
            return "request" if consumed.rowcount else None

    def deliver_one(self, providers):
        # Only the single sender calls this method. Do not hold the lock during I/O.
        with self.lock:
            now = self.clock()
            row = self.db.execute("""
                SELECT message, device, attempts, provider, token FROM jobs
                JOIN devices ON devices.seq=jobs.device
                WHERE due<=? AND expires>? ORDER BY due LIMIT 1
            """, (now, now)).fetchone()
        if row is None:
            return False
        message, device, attempts, provider, token = row
        retry = None
        try:
            providers[provider].send(token)
        except push.InvalidDevice:
            with self.lock, self.db:
                self.db.execute("DELETE FROM devices WHERE seq=? AND provider=? AND token=?",
                                (device, provider, token))
            return True
        except push.Rejected:
            print(f"Notification refusée par {provider}.", file=sys.stderr)
        except Exception as error:
            # Provider and transport exceptions may contain credentials or tokens.
            retry = error.args[0] if isinstance(error, push.Retry) else 60
            print(f"Envoi impossible via {provider} (essai {attempts + 1}/6).", file=sys.stderr)
        with self.lock, self.db:
            if retry is not None and attempts < 5:
                delay = max(retry, 60 * 2 ** attempts) + random.uniform(0, 10)
                self.db.execute("""
                    UPDATE jobs SET due=?, attempts=attempts+1 WHERE message=? AND device=?
                """, (self.clock() + delay, message, device))
            else:
                self.db.execute("DELETE FROM jobs WHERE message=? AND device=?", (message, device))
        return True


class Handler(BaseHTTPRequestHandler):
    timeout = 10
    disable_nagle_algorithm = True

    def log_message(self, *args):
        # Default logging would include the channel and message ID.
        pass

    def send_error(self, code, message=None, explain=None):
        if code == 501 and getattr(self, "path", "").startswith("/v1/families/"):
            code = 405
        self.reply(code)

    def reply(self, status, body=b"", content_type="application/json", etag=None, reusable=False):
        # Reuse only successful, fully consumed screen requests. All other
        # routes and malformed requests keep the original close semantics.
        keep = (reusable and self.request_version == "HTTP/1.1" and
                self.headers.get("Connection", "").lower() != "close")
        self.close_connection = not keep
        if keep:
            self.protocol_version = "HTTP/1.1"
        self.send_response_only(status)
        if keep:
            del self.protocol_version
        self.send_header("Connection", "keep-alive" if keep else "close")
        self.send_header("Cache-Control", "no-store")
        if etag:
            self.send_header("ETag", etag)
        if status == 401:
            challenge = "FamillyParent, FamillyJoin" if self.path.startswith("/v1/families/") else "Bearer"
            self.send_header("WWW-Authenticate", challenge)
        if body:
            self.send_header("Content-Type", content_type)
        if status not in (204, 304):
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def body_size(self, content_type, limit):
        types = self.headers.get_all("Content-Type", [])
        if len(types) != 1 or types[0].partition(";")[0].strip().lower() != content_type:
            return self.reply(415)
        lengths = self.headers.get_all("Content-Length", [])
        if not lengths:
            return self.reply(411)
        if len(lengths) != 1 or not re.fullmatch(r"[0-9]+", lengths[0]):
            return self.reply(400)
        if len(lengths[0]) > len(str(limit)) or int(lengths[0]) > limit:
            return self.reply(413)
        return int(lengths[0])

    def handle_screen(self, channel, viewer):
        if "Transfer-Encoding" in self.headers:
            return self.reply(400)
        screens = self.server.screens
        if viewer and self.command != "GET":
            return self.reply(404)
        if self.command == "PUT":
            size = self.body_size(SCREEN_TYPE, MAX_FRAME_BYTES)
            if size is None:
                return
            if size < MIN_FRAME_BYTES:
                return self.reply(400)
        elif self.headers.get_all("Content-Length", []) not in ([], ["0"]):
            return self.reply(400)
        if viewer:
            if screens.has_viewer(channel):
                return self.reply(200, b"active", "text/plain")
            return self.reply(204)
        if self.command == "DELETE":
            screens.delete(channel)
            return self.reply(204)
        # Bound both slow uploads and copies still being sent to slow readers.
        if not screens.transfers.acquire(blocking=False):
            return self.reply(429)
        try:
            if self.command == "GET":
                tags = self.headers.get_all("If-None-Match", [])
                if len(tags) > 1 or tags and not ETAG.fullmatch(tags[0]):
                    return self.reply(400)
                previous = tags[0] if tags else None
                body = screens.get(channel, previous, self.headers.get("Prefer") == "wait=1")
                if body is None:
                    return self.reply(429)
                if not body:
                    return self.reply(204, reusable=True)
                tag = screens.tag(body)
                if previous == tag:
                    return self.reply(304, etag=tag, reusable=True)
                return self.reply(200, body, SCREEN_TYPE, tag, reusable=True)
            status = screens.receive(channel, self.rfile, size)
            return self.reply(status, reusable=status == 204)
        finally:
            screens.transfers.release()

    def handle_family(self):
        route = families.ROUTE.fullmatch(self.path)
        watch = families.LIVE_TIME.fullmatch(self.path)
        apps = self.path in (families.APPS_ROUTE, families.TIME_ROUTE, families.PROFILES_ROUTE)
        if not route and not apps and not watch:
            return self.reply(404)
        if self.command not in ("GET", "PUT") or (watch and self.command != "GET"):
            return self.reply(405)
        headers = self.headers.get_all("Authorization", [])
        pattern = families.APPS_AUTH if apps or (watch and not watch[1]) else families.AUTHORIZATION
        auth = pattern.fullmatch(headers[0]) if len(headers) == 1 else None
        if not auth:
            return self.reply(401)
        if "Transfer-Encoding" in self.headers:
            return self.reply(400)
        data = None
        if self.command == "PUT":
            size = self.body_size("application/json", families.MAX_JSON)
            if size is None:
                return
            raw = self.rfile.read(size)
            if len(raw) != size:
                return self.reply(400)
            try:
                data = families.decode(raw)
            except (ValueError, RecursionError):
                return self.reply(400)
        elif self.headers.get_all("Content-Length", []) not in ([], ["0"]):
            return self.reply(400)
        registry = self.server.boxes.families
        if watch:
            status, body = registry.watch_time(watch, auth)
        elif self.path == families.TIME_ROUTE:
            status, body = registry.screen_time(auth, data)
        elif apps:
            status, body = registry.apps(auth, data, profiles=self.path == families.PROFILES_ROUTE)
        else:
            status, body = registry.handle(route, auth, data)
        self.reply(status, json.dumps(body, separators=(",", ":")).encode("utf-8") if body else b"")

    def handle_managed_play(self, channel, identifier):
        managed = self.server.boxes.managed
        if not managed:
            return self.reply(503)
        if not INSTALLATION_ID.fullmatch(identifier) or "Transfer-Encoding" in self.headers:
            return self.reply(400)
        if self.command == "GET":
            if self.headers.get_all("Content-Length", []) not in ([], ["0"]):
                return self.reply(400)
            state = managed.status(channel, identifier)
            return self.reply(200, state.encode(), "text/plain") if state else self.reply(404)
        size = self.body_size("text/plain", MAX_BYTES)
        if size is None:
            return
        data = self.rfile.read(size)
        if not data or len(data) != size or not data.isascii():
            return self.reply(400)
        answer = data.decode("ascii")
        try:
            approval = managed.verify(channel, identifier, self.headers, answer)
        except managed_play.Rejected as error:
            return self.reply(error.args[0])
        self.reply(self.server.boxes.put(channel + "/answers", identifier, answer, approval))

    def handle_archive(self, route):
        _, slot, upload, index = route.groups()
        deleting = self.command == "DELETE"
        if deleting and upload is not None:
            return self.reply(405)
        if "Transfer-Encoding" in self.headers or "Content-Encoding" in self.headers:
            return self.reply(400)
        archives = self.server.archives
        try:
            issued, removed = apk_archive.timestamps(self.headers, deleting, archives.clock())
        except ValueError:
            return self.reply(400)
        content_type = "application/json" if upload is None else "application/octet-stream"
        if upload is not None:
            index = int(index)
        if self.command == "PUT":
            size = self.body_size(content_type, apk_archive.MAX_JSON if upload is None else apk_archive.MAX_CHUNK)
            if size is None:
                return
            if not size:
                return self.reply(400)
        elif self.headers.get_all("Content-Length", []) not in ([], ["0"]):
            return self.reply(400)

        # Bound both buffering and slow clients. No network I/O under the archive lock.
        if not archives.transfers.acquire(blocking=False):
            return self.reply(429)
        try:
            if deleting:
                return self.reply(archives.delete(slot, issued, removed))
            if self.command == "GET":
                body = archives.get(slot, upload, index, issued)
                return self.reply(200, body, content_type) if body is not None else self.reply(404)
            data = bytearray()
            deadline = time.monotonic() + 120
            while len(data) < size:
                block = self.rfile.read1(min(65536, size - len(data)))
                if not block:
                    return self.reply(400)
                if time.monotonic() >= deadline:
                    return self.reply(408)
                data.extend(block)
            if upload is not None:
                return self.reply(archives.put_chunk(slot, upload, index, data, issued))
            try:
                publication = apk_archive.decode(data)
            except (ValueError, RecursionError):
                return self.reply(400)
            return self.reply(archives.publish(slot, publication, issued))
        except apk_archive.Revoked:
            return self.reply(410)
        except sqlite3.Error as error:
            return self.reply(507 if getattr(error, "sqlite_errorname", "") == "SQLITE_FULL" else 503)
        except (ConnectionError, TimeoutError):
            self.close_connection = True
        finally:
            archives.transfers.release()

    def handle_message(self):
        if self.path.startswith("/v1/families/"):
            return self.handle_family()
        screen = SCREEN_ROUTE.fullmatch(self.path)
        archive = apk_archive.ROUTE.fullmatch(self.path)
        if self.command == "DELETE" and not screen and not archive:
            return self.reply(501)
        subscribe = SUBSCRIBE.fullmatch(self.path) if self.command == "GET" else None
        managed = managed_play.ROUTE.fullmatch(self.path)
        route = archive or managed or subscribe or ROUTE.fullmatch(self.path)
        if not screen and not route:
            return self.reply(404)
        channel = screen[1] if screen else route[1]
        auth = self.headers.get_all("Authorization", [])
        # A bad slot secret must not register a new channel or reserve upload space.
        if archive and auth and not apk_archive.authorized(archive[2], self.headers):
            return self.reply(403)
        authorized = len(auth) == 1 and auth[0].isascii() and self.server.authorize(channel, auth[0])
        if not authorized:
            return self.reply(401)

        if archive:
            return self.handle_archive(archive)

        if managed:
            return self.handle_managed_play(managed[1], managed[2])

        if subscribe:
            preferences = self.headers.get_all("Prefer", [f"wait={DEFAULT_WAIT_SECONDS}"])
            tags = self.headers.get_all("If-None-Match", [])
            if ("Transfer-Encoding" in self.headers or
                    self.headers.get_all("Content-Length", []) not in ([], ["0"]) or
                    len(tags) > 1 or (tags and not ETAG.fullmatch(tags[0])) or
                    len(preferences) != 1 or not re.fullmatch(r"wait=[1-9][0-9]?", preferences[0])):
                return self.reply(400)
            seconds = int(preferences[0][5:])
            if seconds > MAX_WAIT_SECONDS:
                return self.reply(400)
            status, _, tag = self.server.boxes.wait_for_change(
                channel + "/" + subscribe[2], self.headers.get("If-None-Match"), seconds)
            return self.reply(204 if status == 200 else status, etag=tag)

        if screen:
            try:
                return self.handle_screen(screen[1], screen[2])
            except ConnectionError:
                # Stopping a live share can close an in-flight transfer.
                self.close_connection = True
                return
        if route[2] == "push" and not route[3]:
            return self.reply(404)
        poll = bool(route and route[2] == "push" and route[3] and self.command == "GET")
        if not route or (bool(route[3]) != (self.command == "PUT") and not poll):
            return self.reply(404)
        if "Transfer-Encoding" in self.headers:
            return self.reply(400)
        box = route[1] + "/" + route[2]
        if poll:
            try:
                message = self.server.boxes.poll(route[1], route[3])
            except Exception:
                return self.reply(503)
            return self.reply(200, b"request", "text/plain") if message else self.reply(204)
        if self.command == "GET":
            if route[2] == "answers" and self.headers.get("Prefer") == "wait=20":
                status, body, tag = self.server.boxes.wait_for_change(
                    box, self.headers.get("If-None-Match"), ANSWER_WAIT_SECONDS)
                return self.reply(status, body, etag=tag)
            body, tag = self.server.boxes.snapshot(box)
            return self.reply(200, body, etag=tag)

        size = self.body_size("text/plain", MAX_BYTES)
        if size is None:
            return
        data = self.rfile.read(size)
        if not data or len(data) != size or not data.isascii():
            return self.reply(400)
        if route[2] == "push":
            return self.reply(self.server.boxes.register(
                route[1], route[3], data.decode("ascii"), self.server.providers
            ))
        status = self.server.boxes.put(box, route[3], data.decode("ascii"))
        if status == 204:
            self.server.wake.set()
        self.reply(status)

    do_GET = do_PUT = do_DELETE = handle_message


class Relay(ThreadingHTTPServer):
    def __init__(self, address, token="", providers=None, database=":memory:", notifier=None, managed=None):
        if token and not re.fullmatch(r"[!-~]{32,}", token):
            raise ValueError("FAMILLY_RELAY_TOKEN doit contenir au moins 32 caractères ASCII visibles.")
        self.authorization = "Bearer " + token if token else None
        self.screens = ScreenFrames()
        self.boxes = Mailboxes(database=database, notifier=notifier, managed=managed)
        self.archives = apk_archive.Archives(database)
        self.providers = providers or {}
        self.wake = threading.Event()
        self.stopping = False
        self.sender = threading.Thread(target=self.deliver, daemon=True)
        super().__init__(address, Handler)

    def authorize(self, channel, header):
        if self.authorization and hmac.compare_digest(header, self.authorization):
            return True
        return self.boxes.authorize(channel, header)

    def deliver(self):
        while not self.stopping:
            self.wake.clear()
            if not self.boxes.deliver_one(self.providers):
                self.wake.wait(5)

    def serve_forever(self, poll_interval=0.5):
        self.boxes.expire()
        self.archives.collector.start()
        if self.boxes.managed:
            self.boxes.managed.thread.start()
        if self.providers:
            self.sender.start()
        try:
            super().serve_forever(poll_interval)
        finally:
            self.stopping = True
            self.wake.set()
            if self.boxes.managed:
                self.boxes.managed.stop()
            if self.sender.is_alive():
                self.sender.join()

    def server_close(self):
        super().server_close()
        self.archives.close()
        self.boxes.close()

    def service_actions(self):
        self.screens.expire()
        self.boxes.expire()


SQLITE_DB = Path("/var/lib/sqlite/push.sqlite3")
LEGACY_DB = Path("/data/push.sqlite3")


def _on_volume(database):
    # Docker bind mounts can share a device number with the container root.
    # Check the innermost mount, including a possible tmpfs inside the volume.
    mount, kind = Path("/"), None
    with open("/proc/self/mounts", encoding="utf-8", errors="replace") as mounts:
        for line in mounts:
            _, target, fs, *_ = line.split()
            path = Path(re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), target))
            if path in database.parents and len(path.parts) >= len(mount.parts):
                mount, kind = path, fs
    return mount != Path("/") and kind not in {"tmpfs", "ramfs"}


def database_path():
    """Resolve the server's SQLite file before accepting family registrations."""
    configured = os.environ.get("FAMILLY_RELAY_DB")
    require_volume = os.environ.get("FAMILLY_RELAY_REQUIRE_VOLUME") == "1"
    if configured is None and not require_volume:
        directory = Path.home() / ".local" / "share" / "familly-mdm"
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        return directory / "push.sqlite3"
    if not configured or not configured.strip() or configured == ":memory:":
        raise ValueError("FAMILLY_RELAY_DB doit désigner un fichier SQLite persistant.")
    database = Path(configured).resolve()
    if require_volume:
        # Older images defaulted to /data even when Coolify mounted SQLite
        # elsewhere. Keep a custom path, and never fall back to the image layer.
        if database in (SQLITE_DB, LEGACY_DB):
            if _on_volume(SQLITE_DB):
                if LEGACY_DB.is_file() and not SQLITE_DB.exists():
                    raise ValueError(
                        "Base existante dans /data. Copiez-la dans /var/lib/sqlite "
                        "avant de démarrer le relais."
                    )
                if (Path(str(LEGACY_DB) + ".archives").is_file()
                        and not Path(str(SQLITE_DB) + ".archives").exists()):
                    raise ValueError(
                        "Archives existantes dans /data. Copiez la base d’archives dans "
                        "/var/lib/sqlite avant de démarrer le relais."
                    )
                return SQLITE_DB
            if LEGACY_DB.is_file() and _on_volume(LEGACY_DB):
                return LEGACY_DB
        if not _on_volume(database):
            raise ValueError(
                "Stockage du relais non persistant. Montez le volume SQLite dans "
                "/var/lib/sqlite et conservez la base existante avant de redéployer."
            )
    return database


if __name__ == "__main__":
    host = os.environ.get("FAMILLY_RELAY_HOST", "127.0.0.1")
    port = int(os.environ.get("FAMILLY_RELAY_PORT", "8080"))
    token = os.environ.get("FAMILLY_RELAY_TOKEN", "")
    try:
        os.umask(0o077)
        database = database_path()
        print(f"Base SQLite du relais : {database}", flush=True)
        redis_url = os.environ.get("FAMILLY_RELAY_REDIS_URL", "")
        notifier = None
        if redis_url and redis is not None:
            try:
                notifier = redis.Redis.from_url(
                    redis_url, decode_responses=True, socket_connect_timeout=1,
                    socket_timeout=1, retry=Retry(NoBackoff(), 0),
                )
            except ValueError:
                print("Configuration Redis invalide, synchronisation locale.", file=sys.stderr)
        elif redis_url:
            print("Dépendance Redis absente, synchronisation locale.", file=sys.stderr)
        managed = managed_play.configured(os.environ.get("FAMILLY_MANAGED_PLAY_FILE"), database)
        with Relay((host, port), token, push.configured_providers(), database, notifier, managed) as relay:
            relay.serve_forever()
    except ValueError as error:
        raise SystemExit(str(error))
