"""Short-lived, opaque messages between paired phones. Run behind an HTTPS proxy."""

import hmac
import json
import os
import random
import re
import sqlite3
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import push


MAX_BYTES = 8192
MAX_PER_BOX = 32
MAX_TOTAL = 2048
TTL = 7 * 24 * 60 * 60
ROUTE = re.compile(r"/v1/([0-9a-f]{32})/(requests|answers|push)(?:/([0-9a-f]{32}))?")


MAX_DEVICES = 8
MAX_SUBSCRIPTIONS = 1024
SUBSCRIPTION_TTL = 90 * 24 * 60 * 60


class Mailboxes:
    """Write the envelope and its notification jobs atomically, on a single relay."""

    def __init__(self, clock=time.time, database=":memory:"):
        self.clock = clock
        self.lock = threading.Lock()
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
        """)
        self.position = self.db.execute("SELECT COALESCE(MAX(position),0) FROM messages").fetchone()[0]

    def _expire(self, now):
        self.db.execute("DELETE FROM messages WHERE written <= ?", (now - TTL,))
        self.db.execute("DELETE FROM devices WHERE touched <= ?", (now - SUBSCRIPTION_TTL,))
        self.db.execute("DELETE FROM jobs WHERE expires <= ?", (now,))

    def expire(self):
        with self.lock, self.db:
            self._expire(self.clock())

    def register(self, channel, device, body, providers):
        with self.lock, self.db:
            if body == "off":
                self.db.execute("DELETE FROM devices WHERE channel=? AND id=?", (channel, device))
                return 204
            if not push.REGISTRATION.fullmatch(body):
                return 400
            provider, token = body.split(":", 1)
            if provider not in providers:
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
                "DELETE FROM devices WHERE channel=? AND id<>? AND provider=? AND token=?",
                (channel, device, provider, token),
            )
            self.db.execute("""
                INSERT INTO devices(channel, id, provider, token, touched) VALUES(?,?,?,?,?)
                ON CONFLICT(channel,id) DO UPDATE SET provider=excluded.provider,
                    token=excluded.token, touched=excluded.touched
            """, (channel, device, provider, token, now))
            return 204

    def put(self, box, message_id, text):
        with self.lock, self.db:
            now = self.clock()
            self._expire(now)
            self.position += 1
            changed = self.db.execute(
                "UPDATE messages SET body=?, written=?, position=? WHERE box=? AND id=?",
                (text, now, self.position, box, message_id),
            )
            if changed.rowcount:
                return  # A child sync re-encrypts the same request every time.
            seq = self.db.execute(
                "INSERT INTO messages(box,id,body,written,position) VALUES(?,?,?,?,?)",
                (box, message_id, text, now, self.position),
            ).lastrowid
            channel, _, direction = box.partition("/")
            if direction == "requests":
                self.db.execute("""
                    INSERT INTO jobs(message, device, due, expires)
                    SELECT ?,seq,?,? FROM devices WHERE channel=?
                    AND NOT EXISTS (SELECT 1 FROM messages WHERE box=? AND id=?)
                """, (seq, now, now + 3600, channel, channel + "/answers", message_id))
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

    def get(self, box):
        with self.lock, self.db:
            self._expire(self.clock())
            return [row[0] for row in self.db.execute(
                "SELECT body FROM messages WHERE box=? ORDER BY position DESC", (box,)
            )]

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

    def log_message(self, *args):
        # Default logging would include the channel and message ID.
        pass

    def send_error(self, code, message=None, explain=None):
        self.reply(code)

    def reply(self, status, body=b""):
        self.close_connection = True
        self.send_response_only(status)
        self.send_header("Connection", "close")
        self.send_header("Cache-Control", "no-store")
        if status == 401:
            self.send_header("WWW-Authenticate", "Bearer")
        if body:
            self.send_header("Content-Type", "application/json")
        if status != 204:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def handle_message(self):
        auth = self.headers.get_all("Authorization", [])
        if len(auth) != 1 or not auth[0].isascii() or not hmac.compare_digest(
            auth[0], self.server.authorization
        ):
            return self.reply(401)

        route = ROUTE.fullmatch(self.path)
        if not route or bool(route[3]) != (self.command == "PUT"):
            return self.reply(404)
        if "Transfer-Encoding" in self.headers:
            return self.reply(400)
        box = route[1] + "/" + route[2]
        if route[2] == "push" and self.command != "PUT":
            return self.reply(404)
        if self.command == "GET":
            messages = self.server.boxes.get(box)
            return self.reply(200, json.dumps(messages).encode("ascii"))

        types = self.headers.get_all("Content-Type", [])
        if len(types) != 1 or types[0].partition(";")[0].strip().lower() != "text/plain":
            return self.reply(415)
        lengths = self.headers.get_all("Content-Length", [])
        if not lengths:
            return self.reply(411)
        if len(lengths) != 1 or not re.fullmatch(r"[0-9]+", lengths[0]):
            return self.reply(400)
        if len(lengths[0]) > 4 or int(lengths[0]) > MAX_BYTES:
            return self.reply(413)
        size = int(lengths[0])
        data = self.rfile.read(size)
        if not data or len(data) != size or not data.isascii():
            return self.reply(400)
        if route[2] == "push":
            return self.reply(self.server.boxes.register(
                route[1], route[3], data.decode("ascii"), self.server.providers
            ))
        self.server.boxes.put(box, route[3], data.decode("ascii"))
        self.server.wake.set()
        self.reply(204)

    do_GET = do_PUT = handle_message


class Relay(ThreadingHTTPServer):
    def __init__(self, address, token, providers=None, database=":memory:"):
        if not re.fullmatch(r"[!-~]{32,}", token):
            raise ValueError("FAMILLY_RELAY_TOKEN doit contenir au moins 32 caractères ASCII visibles.")
        self.authorization = "Bearer " + token
        self.boxes = Mailboxes(database=database)
        self.providers = providers or {}
        self.wake = threading.Event()
        self.stopping = False
        self.sender = threading.Thread(target=self.deliver, daemon=True)
        super().__init__(address, Handler)

    def deliver(self):
        while not self.stopping:
            self.wake.clear()
            if not self.boxes.deliver_one(self.providers):
                self.wake.wait(5)

    def serve_forever(self, poll_interval=0.5):
        self.boxes.expire()
        if self.providers:
            self.sender.start()
        try:
            super().serve_forever(poll_interval)
        finally:
            self.stopping = True
            self.wake.set()
            if self.sender.is_alive():
                self.sender.join()

    def server_close(self):
        super().server_close()
        self.boxes.db.close()

    def service_actions(self):
        self.boxes.expire()


if __name__ == "__main__":
    host = os.environ.get("FAMILLY_RELAY_HOST", "127.0.0.1")
    token = os.environ.get("FAMILLY_RELAY_TOKEN", "")
    try:
        os.umask(0o077)
        database = os.environ.get("FAMILLY_RELAY_DB", ":memory:")
        with Relay((host, 8080), token, push.configured_providers(), database) as relay:
            relay.serve_forever()
    except ValueError as error:
        raise SystemExit(str(error))
