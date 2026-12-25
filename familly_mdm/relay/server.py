"""Short-lived, opaque messages between paired phones. Run behind an HTTPS proxy."""

import hmac
import json
import os
import re
import threading
import time
from collections import OrderedDict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


MAX_BYTES = 8192
MAX_PER_BOX = 32
MAX_TOTAL = 2048
TTL = 7 * 24 * 60 * 60
ROUTE = re.compile(r"/v1/([0-9a-f]{32})/(requests|answers)(?:/([0-9a-f]{32}))?")


class Mailboxes:
    """Keep one bounded queue ordered by last write across all mailboxes."""

    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.entries = OrderedDict()
        self.lock = threading.Lock()

    def _expire(self, now):
        while self.entries:
            written, _ = next(iter(self.entries.values()))
            if written + TTL > now:
                break
            self.entries.popitem(last=False)

    def expire(self):
        with self.lock:
            self._expire(self.clock())

    def put(self, box, message_id, text):
        with self.lock:
            now = self.clock()
            self._expire(now)
            key = (box, message_id)
            self.entries[key] = (now, text)
            self.entries.move_to_end(key)
            matching = [k for k in self.entries if k[0] == box]
            if len(matching) > MAX_PER_BOX:
                del self.entries[matching[0]]
            if len(self.entries) > MAX_TOTAL:
                self.entries.popitem(last=False)

    def get(self, box):
        with self.lock:
            self._expire(self.clock())
            return [
                text
                for (destination, _), (_, text) in reversed(self.entries.items())
                if destination == box
            ]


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
        box = (route[1], route[2])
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
        self.server.boxes.put(box, route[3], data.decode("ascii"))
        self.reply(204)

    do_GET = do_PUT = handle_message


class Relay(ThreadingHTTPServer):
    def __init__(self, address, token):
        if not re.fullmatch(r"[!-~]{32,}", token):
            raise ValueError("FAMILLY_RELAY_TOKEN doit contenir au moins 32 caractères ASCII visibles.")
        self.authorization = "Bearer " + token
        self.boxes = Mailboxes()
        super().__init__(address, Handler)

    def service_actions(self):
        self.boxes.expire()


if __name__ == "__main__":
    host = os.environ.get("FAMILLY_RELAY_HOST", "127.0.0.1")
    token = os.environ.get("FAMILLY_RELAY_TOKEN", "")
    try:
        with Relay((host, 8080), token) as relay:
            relay.serve_forever()
    except ValueError as error:
        raise SystemExit(str(error))
