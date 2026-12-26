import io
import hashlib
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr
from http.client import HTTPConnection
from unittest.mock import patch

from server import MAX_SCREEN_TRANSFERS, MAX_SCREENS, VIEWER_TTL, Relay, ScreenFrames


TOKEN = "ab" * 16
HEADERS = {"Authorization": "Bearer " + TOKEN, "Content-Type": "application/octet-stream"}
CHANNEL = "a" * 32
SCREEN = "/v1/" + CHANNEL + "/screen"
VIEWER = SCREEN + "/viewer"
OTHER = "/v1/" + "b" * 32 + "/screen"
FRAME = b"\x00\xff" + b"x" * 35


class ScreenTest(unittest.TestCase):
    def setUp(self):
        self.relay = Relay(("127.0.0.1", 0), TOKEN)
        worker = threading.Thread(target=self.relay.serve_forever, args=(0.02,))
        worker.start()
        self.addCleanup(self.relay.server_close)
        self.addCleanup(worker.join)
        self.addCleanup(self.relay.shutdown)

    def call(self, method, path=SCREEN, body=None, headers=HEADERS, extra=()):
        client = HTTPConnection(*self.relay.server_address, timeout=3)
        try:
            client.putrequest(method, path)
            for name, value in [*headers.items(), *extra]:
                client.putheader(name, value)
            if body is not None and "Content-Length" not in headers:
                client.putheader("Content-Length", str(len(body)))
            client.endheaders(body)
            response = client.getresponse()
            self.assertEqual(response.getheader("Cache-Control"), "no-store")
            self.assertIsNone(response.getheader("Location"))
            if response.status == 200 and path.endswith("/screen"):
                self.assertEqual(response.getheader("Content-Type"), "application/octet-stream")
            return response.status, response.read()
        finally:
            client.close()

    def test_binary_overwrite_isolation_and_idempotent_stop(self):
        self.assertEqual(self.call("GET"), (204, b""))
        self.assertEqual(self.call("PUT", body=FRAME), (204, b""))
        self.assertEqual(self.call("GET"), (200, FRAME))
        self.assertEqual(self.call("GET", OTHER), (204, b""))
        self.assertEqual(self.call("PUT", OTHER, FRAME), (204, b""))
        largest = bytes(range(256)) * 1024
        self.assertEqual(self.call("PUT", body=largest), (204, b""))
        for _ in range(2):
            self.assertEqual(self.call("GET"), (200, largest))
        with self.relay.boxes.lock:
            for table in ("messages", "jobs", "devices"):
                self.assertEqual(self.relay.boxes.db.execute("SELECT COUNT(*) FROM " + table).fetchone(), (0,))
        for _ in range(2):
            self.assertEqual(self.call("DELETE"), (204, b""))
        self.assertEqual(self.call("GET"), (204, b""))
        self.assertEqual(self.call("GET", OTHER), (200, FRAME))

    def observe_waits(self):
        screens = self.relay.screens
        publisher, reader = threading.Event(), threading.Event()
        original = screens._wait

        def wait(pending, channel):
            if channel == CHANNEL:
                event = publisher if pending is screens.waiting_publishers else reader
                event.set()
            return original(pending, channel)

        observer = patch.object(screens, "_wait", wait)
        observer.start()
        self.addCleanup(observer.stop)
        return publisher, reader

    def test_follow_new_frames_without_duplicate_transfers_or_reconnecting(self):
        client = HTTPConnection(*self.relay.server_address, timeout=4)
        self.addCleanup(client.close)
        def request(method, body=None, **headers):
            client.request(method, SCREEN, body=body, headers={**HEADERS, **headers})
            result = client.getresponse()
            return result.status, result.getheader("ETag"), result.read()
        self.assertEqual(request("PUT", FRAME)[0], 204)
        sock = client.sock
        self.assertIsNotNone(sock)
        tag = '"' + hashlib.sha256(FRAME).hexdigest() + '"'
        self.assertEqual(request("GET"), (200, tag, FRAME))
        with patch("server.SCREEN_WAIT", 0.01):
            self.assertEqual(request("GET", **{"If-None-Match": tag}), (304, tag, b""))
        self.assertIs(client.sock, sock)
        self.assertEqual(request("PUT", FRAME + b"2")[0], 204)
        self.assertEqual(request("PUT", FRAME + b"3")[0], 204)
        self.assertEqual(request("GET", **{"If-None-Match": tag})[2], FRAME + b"3")
        self.assertIs(client.sock, sock)
        self.assertEqual(self.call("GET", extra=[("If-None-Match", "bad")]), (400, b""))
        self.assertEqual(self.call("GET", extra=[("If-None-Match", tag)] * 2), (400, b""))

    @patch("server.SCREEN_WAIT", 5)
    def test_multiple_parents_receive_next_frame_and_stop_immediately(self):
        live = {**HEADERS, "Prefer": "wait=1"}
        screens = self.relay.screens
        original = screens._wait
        ready = threading.Event()
        def wait(pending, channel):
            if screens.reader_count == 2:
                ready.set()
            return original(pending, channel)
        with patch.object(screens, "_wait", wait), ThreadPoolExecutor(max_workers=2) as pool:
            for frame in (FRAME, FRAME + b"2", None):
                ready.clear()
                readers = [pool.submit(self.call, "GET", headers=live) for _ in range(2)]
                self.assertTrue(ready.wait(2))
                if frame:
                    self.assertEqual(self.call("PUT", body=frame), (204, b""))
                    expected = (200, frame)
                    live["If-None-Match"] = '"' + hashlib.sha256(frame).hexdigest() + '"'
                else:
                    self.assertEqual(self.call("DELETE"), (204, b""))
                    expected = (204, b"")
                for reader in readers:
                    self.assertEqual(reader.result(timeout=2), expected)
        self.assertFalse(screens.waiting_readers)
        self.assertFalse(screens.waiters)
        self.assertEqual(screens.reader_count, 0)

    @patch("server.SCREEN_WAIT", 5)
    def test_opening_the_view_returns_the_first_upload_on_the_same_request(self):
        publisher, reader = self.observe_waits()
        with ThreadPoolExecutor(max_workers=2) as pool:
            interest = pool.submit(self.call, "GET", VIEWER)
            self.assertTrue(publisher.wait(2))
            self.assertEqual(self.call("GET", OTHER), (204, b""))
            self.assertEqual(self.call("GET", headers={}), (401, b""))
            self.assertFalse(interest.done())
            first = pool.submit(self.call, "GET")
            self.assertTrue(reader.wait(2))
            self.assertEqual(interest.result(timeout=2), (200, b"active"))
            self.assertEqual(self.call("PUT", OTHER, FRAME), (204, b""))
            self.assertFalse(first.done())
            self.assertEqual(self.call("PUT", body=FRAME), (204, b""))
            self.assertEqual(first.result(timeout=2), (200, FRAME))
        self.assertFalse(self.relay.screens.waiting_publishers)
        self.assertFalse(self.relay.screens.waiting_readers)

    @patch("server.SCREEN_WAIT", 5)
    def test_stop_cancels_the_wait_for_a_viewer_or_first_image(self):
        publisher, reader = self.observe_waits()
        for open_view in (False, True):
            publisher.clear()
            with ThreadPoolExecutor(max_workers=2) as pool:
                interest = pool.submit(self.call, "GET", VIEWER)
                self.assertTrue(publisher.wait(2))
                pending = interest
                if open_view:
                    pending = pool.submit(self.call, "GET")
                    self.assertTrue(reader.wait(2))
                    self.assertEqual(interest.result(timeout=2), (200, b"active"))
                self.assertEqual(self.call("DELETE"), (204, b""))
                self.assertEqual(pending.result(timeout=2), (204, b""))
            self.assertFalse(self.relay.screens.viewers)
            self.assertFalse(self.relay.screens.waiting_readers)
            self.assertFalse(self.relay.screens.waiting_publishers)

    @patch("server.SCREEN_WAIT", 0.01)
    def test_only_a_valid_frame_read_signals_interest_and_queries_never_renew_it(self):
        now = 0
        self.relay.screens.clock = lambda: now
        self.assertEqual(self.call("GET", VIEWER, headers={}), (401, b""))
        self.assertEqual(self.call("GET", VIEWER, body=b"x"), (400, b""))
        for method in ("PUT", "DELETE"):
            self.assertEqual(self.call(method, VIEWER), (404, b""))
        self.assertEqual(self.call("GET", headers={}), (401, b""))
        self.assertEqual(self.call("GET", body=b"x"), (400, b""))
        self.assertEqual(self.call("GET", VIEWER), (204, b""))
        self.assertEqual(self.call("GET"), (204, b""))
        self.assertEqual(self.call("GET", OTHER + "/viewer"), (204, b""))
        now = VIEWER_TTL - 1
        self.assertEqual(self.call("GET", VIEWER), (200, b"active"))
        self.assertEqual(self.call("PUT", body=FRAME), (204, b""))
        now = VIEWER_TTL
        self.assertEqual(self.call("GET", VIEWER), (204, b""))
        self.assertEqual(self.call("GET"), (200, FRAME))
        self.assertEqual(self.call("GET", VIEWER), (200, b"active"))
        self.assertEqual(self.call("DELETE"), (204, b""))
        self.assertEqual(self.call("GET", VIEWER), (204, b""))
        self.assertFalse(self.relay.screens.waiting_publishers)

    def test_authentication_and_no_logging(self):
        logs = io.StringIO()
        with redirect_stderr(logs):
            self.assertEqual(self.call("PUT", body=FRAME), (204, b""))
            for method in ("GET", "PUT", "DELETE"):
                for headers in ({}, {**HEADERS, "Authorization": "Bearer " + "x" * 32}):
                    self.assertEqual(self.call(method, headers=headers), (401, b""))
                duplicate = [("Authorization", "Bearer " + TOKEN)]
                self.assertEqual(self.call(method, extra=duplicate), (401, b""))
            self.assertEqual(self.call("GET"), (200, FRAME))
            self.assertEqual(self.call("DELETE"), (204, b""))
        self.assertEqual(logs.getvalue(), "")

    def test_route_and_header_constraints(self):
        for path in (SCREEN + "/", SCREEN + "?a=1", SCREEN.upper(), SCREEN + "/" + CHANNEL,
                     SCREEN.replace(CHANNEL, CHANNEL[:-1]), SCREEN.replace(CHANNEL, CHANNEL.upper())):
            self.assertEqual(self.call("GET", path), (404, b""))
            self.assertEqual(self.call("PUT", path, FRAME), (404, b""))
        for method in ("GET", "DELETE"):
            self.assertEqual(self.call(method, body=b"x"), (400, b""))
        self.assertEqual(self.call("PUT", body=FRAME[:-1]), (400, b""))
        self.assertEqual(self.call("PUT"), (411, b""))
        for name, value, status in (
            ("Content-Length", "262145", 413), ("Content-Length", "-1", 400),
            ("Transfer-Encoding", "chunked", 400), ("Content-Type", "text/plain", 415),
        ):
            self.assertEqual(self.call("PUT", headers={**HEADERS, name: value}), (status, b""))
        for name, value, status in (
            ("Content-Length", "37", 400), ("Content-Type", HEADERS["Content-Type"], 415),
        ):
            self.assertEqual(self.call("PUT", body=FRAME, extra=[(name, value)]), (status, b""))
        self.assertEqual(self.call("GET"), (204, b""))

    def test_other_routes_keep_original_methods_and_body_limits(self):
        text = {**HEADERS, "Content-Type": "text/plain"}
        for route in ("requests", "answers", "push"):
            path = f"/v1/{CHANNEL}/{route}/{CHANNEL}"
            self.assertEqual(self.call("PUT", path, b"x" * 8193, text), (413, b""))
            self.assertEqual(self.call("PUT", path, FRAME), (415, b""))
            self.assertEqual(self.call("DELETE", path), (501, b""))

    def test_idle_cleanup_even_without_requests_or_push(self):
        now = 0
        screens = self.relay.screens
        screens.clock = lambda: now
        self.assertEqual(self.call("PUT", body=FRAME), (204, b""))
        expired = threading.Event()
        expire = screens.expire

        def cleanup():
            expire()
            with screens.lock:
                if not screens.frames:
                    expired.set()

        with patch.object(screens, "expire", cleanup):
            now = 5
            self.assertTrue(expired.wait(2))

    def test_transfer_limit_keeps_delete_and_mailboxes_available(self):
        screens = self.relay.screens
        self.assertEqual(self.call("PUT", body=FRAME), (204, b""))
        for _ in range(MAX_SCREEN_TRANSFERS):
            self.assertTrue(screens.transfers.acquire(timeout=1))
            self.addCleanup(screens.transfers.release)
        self.assertEqual(self.call("PUT", body=FRAME), (429, b""))
        self.assertEqual(self.call("GET"), (429, b""))
        self.assertEqual(self.call("DELETE"), (204, b""))
        self.assertEqual(self.call("GET", f"/v1/{CHANNEL}/requests"), (200, b"[]"))


class ScreenFrameTest(unittest.TestCase):
    def setUp(self):
        self.now = 0
        self.screens = ScreenFrames(lambda: self.now)

    def write(self, channel, data=FRAME):
        return self.screens.receive(channel, io.BytesIO(data), len(data))

    def test_saturated_waits_preserve_space_for_uploads_and_fall_back_to_polling(self):
        screens = self.screens
        screens.waiting_publishers = {str(i): threading.Condition(screens.lock) for i in range(MAX_SCREENS)}
        screens.waiting_readers = {
            str(i): threading.Condition(screens.lock) for i in range(MAX_SCREEN_TRANSFERS // 2)
        }
        with patch.object(screens, "_wait", side_effect=AssertionError("wait limit exceeded")):
            self.assertFalse(screens.has_viewer("extra"))
            channel = str(MAX_SCREENS - 1)
            self.assertEqual(screens.get(channel), b"")
            self.assertTrue(screens.has_viewer(channel))
            self.assertEqual(self.write(channel), 204)
            self.assertEqual(screens.get(channel), FRAME)

    def test_waiting_viewers_are_bounded_and_reclaimed_without_uploads(self):
        for i in range(MAX_SCREENS):
            self.assertEqual(self.screens.get(str(i)), b"")
        self.assertIsNone(self.screens.get("extra"))
        self.now += 1
        self.assertEqual(self.screens.get("0"), b"")
        self.now = VIEWER_TTL
        self.screens.expire()
        self.assertEqual(list(self.screens.viewers), ["0"])
        self.assertEqual(self.screens.get("extra"), b"")
        self.assertFalse(self.screens.frames)

    def test_expiry_runs_from_last_write_and_reads_do_not_extend_it(self):
        self.write(CHANNEL)
        self.now = 4
        self.assertEqual(self.screens.get(CHANNEL), FRAME)
        self.now = 5
        self.assertEqual(self.screens.get(CHANNEL), b"")
        self.write(CHANNEL)
        self.now = 6
        self.write(CHANNEL, FRAME + b"2")
        self.now = 10
        self.assertEqual(self.screens.get(CHANNEL), FRAME + b"2")
        self.now = 11
        self.assertEqual(self.screens.get(CHANNEL), b"")

    def test_global_limit_allows_replacements_and_reclaims_expired_slots(self):
        for i in range(MAX_SCREENS):
            self.assertEqual(self.write(str(i)), 204)
        self.assertEqual(self.write("0", FRAME + b"new"), 204)
        self.assertEqual(self.write("extra"), 429)
        self.now = 5
        self.assertEqual(self.write("extra"), 204)

    def test_late_upload_cannot_resurrect_stopped_or_replaced_frame(self):
        def stop_during_read(size):
            self.screens.delete(CHANNEL)
            return FRAME

        def replace_during_read(size):
            self.write(CHANNEL, FRAME + b"2")
            return FRAME

        stream = io.BytesIO(FRAME)
        with patch.object(stream, "read", stop_during_read):
            self.assertEqual(self.screens.receive(CHANNEL, stream, len(FRAME)), 204)
        self.assertEqual(self.screens.get(CHANNEL), b"")
        with patch.object(stream, "read", replace_during_read):
            self.assertEqual(self.screens.receive(CHANNEL, stream, len(FRAME)), 204)
        self.assertEqual(self.screens.get(CHANNEL), FRAME + b"2")
        self.assertEqual(self.screens.receive(CHANNEL, stream, len(FRAME) + 1), 400)
        self.assertEqual(self.screens.uploads, {})


if __name__ == "__main__":
    unittest.main()
