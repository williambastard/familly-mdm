import io
import json
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr
from http.client import HTTPConnection
from unittest.mock import MagicMock, Mock, patch

from server import MAX_BYTES, MAX_PER_BOX, MAX_TOTAL, TTL, Mailboxes, Relay


TOKEN = "ab" * 16
AUTH = {"Authorization": f"Bearer {TOKEN}", "Content-Type": "text/plain; charset=UTF-8"}
REQUESTS = "/v1/" + "a" * 32 + "/requests"
ANSWERS = "/v1/" + "a" * 32 + "/answers"
FIRST = "/" + "0" * 32
SECOND = "/" + "1" * 32
PUBSUB = "/v1/" + "a" * 32 + "/pub/sub/"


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
        return self.read_tag(ANSWERS, tag, 20)

    def test_first_installation_decision_wins_and_notifies_other_parents(self):
        identifier = "/1763ca80d9e342b6a321fd482b73ce01"
        self.assertEqual(self.call("PUT", REQUESTS + identifier, b"request")[0], 204)
        _, _, before = self.read_tag(REQUESTS)
        barrier = threading.Barrier(2)

        def answer(body):
            barrier.wait(timeout=2)
            return self.call("PUT", ANSWERS + identifier, body)[0], body

        with ThreadPoolExecutor(2) as executor:
            results = dict(executor.map(answer, [b"yes", b"no"]))
        self.assertEqual(set(results), {204, 409})
        self.assertEqual(self.get(ANSWERS), [results[204].decode()])
        status, body, after = self.read_tag(PUBSUB + "requests", before)
        self.assertEqual((status, body), (204, b""))
        self.assertNotEqual(before, after)
        self.assertEqual(self.get(REQUESTS), ["request"])
        self.assertEqual(self.call("PUT", ANSWERS + identifier, results[204]), (204, b""))
        self.assertEqual(self.read_tag(REQUESTS)[2], after)
        self.assertEqual(self.call("PUT", ANSWERS + identifier, results[409]), (409, b""))
        self.assertEqual(self.get(ANSWERS), [results[204].decode()])

    def test_only_v4_decisions_affect_request_subscriptions(self):
        notifier = MagicMock()
        self.server.boxes.notifier = notifier
        for key in ["ac000000000000000000000000000001", "1763ca80d9e332b6a321fd482b73ce01",
                    "1763ca80d9e342b6c321fd482b73ce01"]:
            self.call("PUT", REQUESTS + "/" + key, b"request")
            tag = self.read_tag(REQUESTS)[2]
            for value in (b"old", b"new"):
                self.assertEqual(self.call("PUT", ANSWERS + "/" + key, value)[0], 204)
            self.assertEqual(self.get(ANSWERS)[0], "new")
            self.assertEqual(self.read_tag(REQUESTS)[2], tag)
        key = "/1763ca80d9e342b68321fd482b73ce01"
        self.call("PUT", REQUESTS + key, b"request")
        notifier.publish.reset_mock()
        self.assertEqual(self.call("PUT", ANSWERS + key, b"yes")[0], 204)
        for box in ["requests", "answers"]:
            notifier.publish.assert_any_call("familly:sync:" + "a" * 32 + "/" + box, "changed")

    def read_tag(self, path, tag=None, seconds=2):
        headers = {**AUTH, "Prefer": f"wait={seconds}"}
        if tag is not None:
            headers["If-None-Match"] = tag
        connection = HTTPConnection(*self.server.server_address, timeout=3)
        try:
            connection.request("GET", path, headers=headers)
            response = connection.getresponse()
            return response.status, response.read(), response.getheader("ETag")
        finally:
            connection.close()

    def test_subscriptions_only_signal_the_selected_channel_and_direction(self):
        for box, other in [(REQUESTS, ANSWERS), (ANSWERS, REQUESTS)]:
            path = PUBSUB + box.split("/")[-1]
            _, _, tag = self.read_tag(box)
            self.assertRegex(tag, '^"[a-f0-9]{64}"$')
            self.assertEqual(self.read_tag(path), (204, b"", tag))
            changed = self.server.boxes.changed
            wait = changed.wait
            started = threading.Event()

            def notified(timeout):
                started.set()
                return wait(timeout)

            with patch.object(changed, "wait", notified), ThreadPoolExecutor() as pool:
                waiting = pool.submit(self.read_tag, path, tag)
                self.assertTrue(started.wait(1))
                self.call("PUT", other + SECOND, b"other direction")
                self.call("PUT", box.replace("a" * 32, "b" * 32) + FIRST, b"other family")
                self.assertFalse(waiting.done())
                self.assertEqual(self.call("PUT", box + FIRST, b"encrypted")[0], 204)
                status, body, current = waiting.result(timeout=1)
                self.assertEqual((status, body), (204, b""))
                self.assertNotEqual(current, tag)
                self.assertEqual(current, self.read_tag(box)[2])
            # A replacement while disconnected must be visible on reconnect.
            self.call("PUT", box + FIRST, b"replacement")
            newest = self.read_tag(box)[2]
            self.assertNotEqual(newest, current)
            self.assertEqual(self.read_tag(path, current), (204, b"", newest))

    def test_subscription_validation_timeout_and_capacity(self):
        path = PUBSUB + "answers"
        self.assertEqual(self.call("GET", path, headers={})[0], 401)
        paired = {"Authorization": "Familly " + "a" * 64}
        self.assertEqual(self.call("GET", path, headers=paired)[0], 204)
        other = {"Authorization": "Familly " + "b" * 64}
        self.assertEqual(self.call("GET", path, headers=other)[0], 401)
        self.assertEqual(self.call("GET", PUBSUB + "push")[0], 404)
        self.assertEqual(self.call("PUT", path, b"x")[0], 404)
        self.assertEqual(self.call("GET", path, b"x")[0], 400)
        for value in ("wait=0", "wait=31", "wait=5.0", "wait=-1", "wait=3,wait=4"):
            self.assertEqual(self.call("GET", path, headers={**AUTH, "Prefer": value})[0], 400)
        self.assertEqual(self.read_tag(path, "invalid")[0], 400)
        _, _, tag = self.read_tag(path)
        self.assertEqual(self.read_tag(path, tag, 1), (304, b"", tag))
        with patch.object(self.server.boxes, "wait_slots", threading.BoundedSemaphore(0)):
            self.assertEqual(self.read_tag(path, tag), (429, b"", None))
            self.assertEqual(self.get(ANSWERS), [])

    def test_redis_publish_and_subscribe_recheck_sqlite_after_ack(self):
        notifier = MagicMock()
        self.server.boxes.notifier = notifier
        subscriber = notifier.pubsub.return_value.__enter__.return_value
        _, _, tag = self.read_tag(REQUESTS)

        def acknowledge(timeout):
            self.call("PUT", REQUESTS + FIRST, b"encrypted")
            return {"type": "subscribe"}

        subscriber.get_message.side_effect = acknowledge
        status, body, current = self.read_tag(PUBSUB + "requests", tag)
        self.assertEqual((status, body), (204, b""))
        self.assertNotEqual(current, tag)
        topic = "familly:sync:" + "a" * 32 + "/requests"
        subscriber.subscribe.assert_called_once_with(topic)
        notifier.publish.assert_called_once_with(topic, "changed")
        self.call("PUT", REQUESTS + FIRST, b"updated")
        self.assertEqual(notifier.publish.call_count, 2)
        self.assertEqual(self.get(REQUESTS), ["updated"])

    def test_redis_failure_keeps_local_subscriptions_and_messages(self):
        notifier = Mock()
        notifier.pubsub.side_effect = OSError("private")
        notifier.publish.side_effect = OSError("private")
        self.server.boxes.notifier = notifier
        _, _, tag = self.read_tag(ANSWERS)
        with redirect_stderr(io.StringIO()) as logs:
            self.assertEqual(self.call("PUT", ANSWERS + FIRST, b"encrypted")[0], 204)
            self.assertEqual(self.read_tag(PUBSUB + "answers", tag)[0], 204)
        self.assertNotIn("private", logs.getvalue())
        self.assertEqual(self.get(ANSWERS), ["encrypted"])

    def test_wait_answers_wakes_on_new_decision_or_replacement(self):
        status, body, tag = self.wait_answers()
        self.assertEqual((status, body), (200, b"[]"))
        self.assertRegex(tag, '^"[a-f0-9]{64}"$')
        changed = self.server.boxes.changed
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
