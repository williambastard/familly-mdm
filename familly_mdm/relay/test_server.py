import io
import json
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr
from http.client import HTTPConnection
from unittest.mock import patch

from server import MAX_BYTES, MAX_PER_BOX, MAX_TOTAL, TTL, Mailboxes, Relay


TOKEN = "ab" * 16
AUTH = {"Authorization": f"Bearer {TOKEN}", "Content-Type": "text/plain; charset=UTF-8"}
REQUESTS = "/v1/" + "a" * 32 + "/requests"
ANSWERS = "/v1/" + "a" * 32 + "/answers"
FIRST = "/" + "0" * 32
SECOND = "/" + "1" * 32


class RelayTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = Relay(("127.0.0.1", 0), TOKEN)
        cls.worker = threading.Thread(target=cls.server.serve_forever)
        cls.worker.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.worker.join()
        cls.server.server_close()

    def setUp(self):
        self.server.boxes = Mailboxes()

    def call(self, method, path, body=None, headers=AUTH):
        connection = HTTPConnection(*self.server.server_address, timeout=3)
        try:
            connection.request(method, path, body, headers)
            response = connection.getresponse()
            self.assertEqual(response.getheader("Cache-Control"), "no-store")
            return response.status, response.read()
        finally:
            connection.close()

    def get(self, path):
        status, body = self.call("GET", path)
        self.assertEqual(status, 200)
        return json.loads(body)

    def test_bad_configuration(self):
        for token in ("a" * 31, "a" * 32 + " ", "é" * 32):
            with self.assertRaises(ValueError):
                Relay(("127.0.0.1", 0), token)
        server = Relay(("127.0.0.1", 0))
        self.addCleanup(server.server_close)
        self.assertIsNone(server.authorization)

    def test_auth_required_and_no_access_logs(self):
        logs = io.StringIO()
        with redirect_stderr(logs):
            for headers in ({}, {**AUTH, "Authorization": "Bearer " + "x" * 32}):
                self.assertEqual(self.call("GET", REQUESTS, headers=headers)[0], 401)
                self.assertEqual(self.call("PUT", REQUESTS + FIRST, b"x", headers)[0], 401)
            self.assertEqual(self.get(REQUESTS), [])
            self.assertEqual(self.call("PUT", REQUESTS + FIRST, b"secret"), (204, b""))
        self.assertEqual(logs.getvalue(), "")

    def test_overwrite_order_and_separation(self):
        self.assertEqual(self.get(REQUESTS), [])
        for suffix, message in [(FIRST, b"one"), (SECOND, b"two"), (FIRST, b"edited")]:
            self.assertEqual(self.call("PUT", REQUESTS + suffix, message), (204, b""))
        self.assertEqual(self.get(REQUESTS), ["edited", "two"])
        self.assertEqual(self.get(ANSWERS), [])
        self.assertEqual(self.get(REQUESTS.replace("a" * 32, "b" * 32)), [])
        self.assertEqual(self.call("PUT", ANSWERS + FIRST, b"yes"), (204, b""))
        self.assertEqual(self.get(ANSWERS), ["yes"])
        self.assertEqual(self.get(REQUESTS), ["edited", "two"])

    def wait_answers(self, tag=None):
        headers = {**AUTH, "Prefer": "wait=20"}
        if tag is not None:
            headers["If-None-Match"] = tag
        connection = HTTPConnection(*self.server.server_address, timeout=3)
        try:
            connection.request("GET", ANSWERS, headers=headers)
            response = connection.getresponse()
            return response.status, response.read(), response.getheader("ETag")
        finally:
            connection.close()

    def test_wait_answers_wakes_on_new_decision_or_replacement(self):
        status, body, tag = self.wait_answers()
        self.assertEqual((status, body), (200, b"[]"))
        self.assertRegex(tag, '^"[a-f0-9]{64}"$')
        changed = self.server.boxes.answers_changed
        wait = changed.wait
        started = threading.Event()

        def notified(timeout):
            started.set()
            return wait(timeout)

        with patch.object(changed, "wait", notified), ThreadPoolExecutor() as pool:
            for value in ("yes", "replacement"):
                started.clear()
                waiting = pool.submit(self.wait_answers, tag)
                self.assertTrue(started.wait(1))
                self.call("PUT", ANSWERS.replace("a" * 32, "b" * 32) + FIRST, b"unrelated")
                self.assertFalse(waiting.done())
                self.assertEqual(self.call("PUT", ANSWERS + FIRST, value.encode()), (204, b""))
                status, body, new_tag = waiting.result(timeout=2)
                self.assertEqual(status, 200)
                self.assertEqual(json.loads(body), [value])
                self.assertNotEqual(tag, new_tag)
                tag = new_tag
        self.assertEqual(self.get(ANSWERS), ["replacement"])

    def test_unchanged_answers_and_limited_concurrency(self):
        _, _, tag = self.wait_answers()
        with patch("server.ANSWER_WAIT_SECONDS", 0):
            self.assertEqual(self.wait_answers(tag), (304, b"", tag))
        with patch.object(self.server.boxes, "wait_slots", threading.BoundedSemaphore(0)):
            self.assertEqual(self.wait_answers(tag), (429, b"", None))
            self.assertEqual(self.get(ANSWERS), [])
        self.assertEqual(self.call("GET", ANSWERS, headers={"Prefer": "wait=20"})[0], 401)

    def test_strict_routes(self):
        for path in (REQUESTS + FIRST, REQUESTS + "?foo", REQUESTS.upper(), REQUESTS[:-1]):
            self.assertEqual(self.call("GET", path)[0], 404)
        for suffix in ("", FIRST[:-1], FIRST + "a", FIRST + "/", "/" + "F" * 32):
            self.assertEqual(self.call("PUT", REQUESTS + suffix, b"bad")[0], 404)

    def test_body_constraints(self):
        path = REQUESTS + FIRST
        self.assertEqual(self.call("PUT", path, b"", AUTH)[0], 400)
        self.assertEqual(self.call("PUT", path, b"\xff", AUTH)[0], 400)
        self.assertEqual(self.call("PUT", path, b"x" * (MAX_BYTES + 1))[0], 413)
        wrong_type = {**AUTH, "Content-Type": "application/octet-stream"}
        self.assertEqual(self.call("PUT", path, b"x", wrong_type)[0], 415)
        self.assertEqual(self.get(REQUESTS), [])
        self.assertEqual(self.call("PUT", path, b"x" * MAX_BYTES)[0], 204)
        self.assertEqual(self.get(REQUESTS), ["x" * MAX_BYTES])


class MailboxesTest(unittest.TestCase):
    def test_ttl_starts_again_at_overwrite(self):
        now = 0
        boxes = Mailboxes(lambda: now)
        boxes.put("a", "1", "one")
        boxes.put("a", "2", "two")
        now += 1
        boxes.put("a", "1", "updated")
        now = TTL
        self.assertEqual(boxes.get("a"), ["updated"])
        now += 1
        self.assertEqual(boxes.get("a"), [])

    def test_per_box_limit(self):
        boxes = Mailboxes()
        for i in range(MAX_PER_BOX + 1):
            boxes.put("a", str(i), str(i))
        self.assertEqual(boxes.get("a"), [str(i) for i in range(MAX_PER_BOX, 0, -1)])

    def test_global_limit(self):
        boxes = Mailboxes()
        for i in range(MAX_TOTAL + 1):
            boxes.put(str(i), "1", "message")
        self.assertEqual(boxes.get("0"), [])
        self.assertEqual(boxes.get("1"), ["message"])


if __name__ == "__main__":
    unittest.main()
