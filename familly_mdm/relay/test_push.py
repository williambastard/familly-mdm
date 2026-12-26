import io
import json
import os
import queue
import tempfile
import threading
import unittest
from contextlib import redirect_stderr
from http.client import HTTPConnection
from unittest.mock import Mock, patch

import push
from server import MAX_DEVICES, SUBSCRIPTION_TTL, Mailboxes, Relay


CHANNEL = "a" * 32
DEVICE = "f" * 32
APPLE = "ff" * 32
SUBSCRIPTION = "apns:" + APPLE
REQUESTS = CHANNEL + "/requests"
ANSWERS = CHANNEL + "/answers"


class PushServerTest(unittest.TestCase):
    def test_registration_is_private_and_authenticated(self):
        token = "1" * 32
        sent = queue.Queue()
        apple = Mock()
        apple.send.side_effect = sent.put
        relay = Relay(("127.0.0.1", 0), token, {"apns": apple})
        thread = threading.Thread(target=relay.serve_forever)
        thread.start()
        self.addCleanup(relay.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(relay.shutdown)

        def call(method, route, data=None, expected=204, auth=token):
            client = HTTPConnection(*relay.server_address, timeout=3)
            try:
                client.request(method, f"/v1/{CHANNEL}/{route}", data, {
                    "Authorization": "Bearer " + auth,
                    "Content-Type": "text/plain",
                })
                response = client.getresponse()
                self.assertEqual(response.status, expected)
                return response.read()
            finally:
                client.close()

        path = "push/" + DEVICE
        call("PUT", path, SUBSCRIPTION, 401, auth="2" * 32)
        call("GET", "push", expected=404)
        call("GET", path, expected=204)
        call("PUT", "push", SUBSCRIPTION, 404)
        for malformed in ("apns:../" + APPLE, "fcm:abc", "web:" + APPLE, SUBSCRIPTION + "\n"):
            call("PUT", path, malformed, 400)
        for prefix in ("apns:", "apns-sandbox:"):
            status = 204 if prefix == "apns:" else 503
            call("PUT", path, prefix + APPLE, status)
        call("PUT", path, "redis:poll")
        call("PUT", "requests/" + "1" * 32, "first")
        self.assertEqual(call("GET", path, expected=200), b"request")
        call("GET", path)
        call("PUT", path, SUBSCRIPTION)
        call("PUT", "requests/" + "3" * 32, "encrypted")
        self.assertEqual(sent.get(timeout=2), APPLE)
        self.assertEqual(json.loads(call("GET", "requests", expected=200)), ["encrypted", "first"])
        call("PUT", path, "off")
        call("PUT", path, "off")
        call("PUT", "requests/" + "4" * 32, "new")
        self.assertFalse(relay.boxes.deliver_one(relay.providers))
        apple.send.assert_called_once_with(APPLE)


class PushQueueTest(unittest.TestCase):
    def setUp(self):
        self.now = 0
        self.boxes = Mailboxes(lambda: self.now)
        self.addCleanup(self.boxes.db.close)
        self.apple = Mock()
        self.providers = {"apns": self.apple}
        self.assertEqual(self.boxes.register(CHANNEL, DEVICE, SUBSCRIPTION, self.providers), 204)

    def test_repeated_sync_and_answers_do_not_notify(self):
        self.boxes.put("b" * 32 + "/requests", "id", "other family")
        self.boxes.put(ANSWERS, "other", "no")
        self.boxes.put(REQUESTS, "id", "v1")
        self.boxes.put(REQUESTS, "id", "v2")
        self.assertTrue(self.boxes.deliver_one(self.providers))
        self.boxes.put(REQUESTS, "id", "v3")
        self.assertFalse(self.boxes.deliver_one(self.providers))
        self.apple.send.assert_called_once_with(APPLE)
        self.assertEqual(self.boxes.get(REQUESTS), ["v3"])

    def test_status_reports_wake_subscriptions_without_install_alerts(self):
        notifier = Mock()
        self.boxes.notifier = notifier
        self.boxes.register(CHANNEL, "android", "redis:poll", {})
        for message_id in ("0" * 31 + "1", "0" * 31 + "2", "ac" + "0" * 29 + "1", "5c" + "0" * 29 + "1"):
            self.boxes.put(REQUESTS, message_id, "encrypted")
        self.assertEqual(notifier.publish.call_count, 4)
        notifier.rpush.assert_not_called()
        self.assertIsNone(self.boxes.poll(CHANNEL, "android"))
        self.assertFalse(self.boxes.deliver_one(self.providers))

    def test_mixed_devices_refresh_reinstallation_and_unregister(self):
        self.boxes.register(CHANNEL, "other", SUBSCRIPTION, self.providers)
        sandbox = Mock()
        providers = {**self.providers, "apns-sandbox": sandbox}
        self.boxes.register(CHANNEL, "apple", "apns-sandbox:" + APPLE, providers)
        self.boxes.put(REQUESTS, "id", "first")
        other_token = "ab" * 32
        self.boxes.register(CHANNEL, "other", "apns:" + other_token, providers)
        self.assertTrue(self.boxes.deliver_one(providers))
        self.assertTrue(self.boxes.deliver_one(providers))
        self.assertFalse(self.boxes.deliver_one(providers))
        self.apple.send.assert_called_once_with(other_token)
        sandbox.send.assert_called_once_with(APPLE)
        self.boxes.put(REQUESTS, "second", "second")
        self.boxes.register(CHANNEL, "other", "off", providers)
        self.boxes.register(CHANNEL, "apple", "off", providers)
        self.assertFalse(self.boxes.deliver_one(providers))

    def test_retry_backoff_and_answer_cancellation(self):
        self.boxes.put(REQUESTS, "id", "message")
        self.apple.send.side_effect = [OSError("private"), push.Retry(120), None]
        logs = io.StringIO()
        with redirect_stderr(logs):
            self.assertTrue(self.boxes.deliver_one(self.providers))
            self.assertFalse(self.boxes.deliver_one(self.providers))
            self.now += 70
            self.assertTrue(self.boxes.deliver_one(self.providers))
        self.assertNotIn("private", logs.getvalue())
        self.now += 119
        self.assertFalse(self.boxes.deliver_one(self.providers))
        self.now += 11
        self.assertTrue(self.boxes.deliver_one(self.providers))
        self.assertFalse(self.boxes.deliver_one(self.providers))
        self.boxes.put(REQUESTS, "new", "new")
        self.boxes.put(ANSWERS, "new", "answer")
        self.assertFalse(self.boxes.deliver_one(self.providers))

    def test_old_alert_expires_while_its_request_remains_available(self):
        self.boxes.put(REQUESTS, "id", "message")
        self.now += 3600
        self.assertFalse(self.boxes.deliver_one(self.providers))
        self.assertEqual(self.boxes.get(REQUESTS), ["message"])

    def test_rejected_device_is_removed(self):
        self.apple.send.side_effect = push.InvalidDevice
        self.boxes.put(REQUESTS, "id", "message")
        self.assertTrue(self.boxes.deliver_one(self.providers))
        self.boxes.put(REQUESTS, "other", "message")
        self.assertFalse(self.boxes.deliver_one(self.providers))

    def test_limit_and_expiry(self):
        for i in range(1, MAX_DEVICES):
            status = self.boxes.register(CHANNEL, str(i), "apns:" + f"{i:064x}", self.providers)
            self.assertEqual(status, 204)
        self.assertEqual(self.boxes.register(CHANNEL, "extra", "apns:" + "ee" * 32, self.providers), 429)
        self.now = SUBSCRIPTION_TTL
        self.boxes.put(REQUESTS, "id", "message")
        self.assertFalse(self.boxes.deliver_one(self.providers))

    def test_restart_preserves_pending_and_completed_deliveries(self):
        with tempfile.TemporaryDirectory() as directory:
            path = directory + "/store.sqlite3"
            first = Mailboxes(database=path)
            first.register(CHANNEL, DEVICE, SUBSCRIPTION, self.providers)
            first.put(REQUESTS, "id", "message")
            first.db.close()
            second = Mailboxes(database=path)
            self.assertEqual(second.get(REQUESTS), ["message"])
            self.assertTrue(second.deliver_one(self.providers))
            second.db.close()
            third = Mailboxes(database=path)
            third.put(REQUESTS, "id", "reencrypted")
            self.assertFalse(third.deliver_one(self.providers))
            third.db.close()
        self.apple.send.assert_called_once_with(APPLE)

    def test_poll_registration_and_alerts_survive_restart_without_redis(self):
        notifier = Mock()
        with tempfile.TemporaryDirectory() as directory:
            path = directory + "/push.sqlite3"
            first = Mailboxes(database=path, notifier=notifier)
            for device in [DEVICE, "other"]:
                self.assertEqual(first.register(CHANNEL, device, "redis:poll", {}), 204)
            first.put(REQUESTS, "id", "encrypted request")
            first.put(REQUESTS, "id", "replacement")
            notifier.rpush.assert_not_called()
            first.close()
            second = Mailboxes(database=path)
            self.assertEqual(second.register(CHANNEL, DEVICE, "redis:poll", {}), 204)
            self.assertIsNone(second.poll("wrong", DEVICE))
            self.assertEqual(second.poll(CHANNEL, DEVICE), "request")
            self.assertIsNone(second.poll(CHANNEL, DEVICE))
            self.assertEqual(second.get(REQUESTS), ["replacement"])
            second.close()
            third = Mailboxes(database=path)
            self.assertIsNone(third.poll(CHANNEL, DEVICE))
            self.assertEqual(third.poll(CHANNEL, "other"), "request")
            third.close()

    def test_poll_alerts_are_bounded_expire_and_follow_the_registration(self):
        boxes = self.boxes
        boxes.register(CHANNEL, DEVICE, "redis:poll", {})
        for i in range(35):
            boxes.put(REQUESTS, str(i), "encrypted")
        self.assertEqual([boxes.poll(CHANNEL, DEVICE) for _ in range(33)], ["request"] * 32 + [None])
        boxes.put(REQUESTS, "old", "encrypted")
        self.now += 7 * 86400
        self.assertIsNone(boxes.poll(CHANNEL, DEVICE))
        for replacement in ["off", SUBSCRIPTION]:
            boxes.put(REQUESTS, replacement, "encrypted")
            boxes.register(CHANNEL, DEVICE, replacement, self.providers)
            boxes.register(CHANNEL, DEVICE, "redis:poll", {})
            self.assertIsNone(boxes.poll(CHANNEL, DEVICE))


class PushProviderTest(unittest.TestCase):
    def test_bad_production_apns_configuration_preserves_sandbox(self):
        env = {
            "FAMILLY_APNS_KEY_FILE": "production.p8",
            "FAMILLY_APNS_KEY_ID": "prod-id",
            "FAMILLY_APNS_SANDBOX_KEY_FILE": "apple.p8",
            "FAMILLY_APNS_SANDBOX_KEY_ID": "id",
            "FAMILLY_APNS_TEAM_ID": "team",
        }
        logs = io.StringIO()
        sandbox = object()
        with patch.dict(os.environ, env, clear=True), redirect_stderr(logs):
            with patch.object(push, "Apple", side_effect=[ValueError("private"), sandbox]) as apple:
                self.assertEqual(push.configured_providers(), {"apns-sandbox": sandbox})
                self.assertEqual(apple.call_args_list, [
                    unittest.mock.call(False, "production.p8", "prod-id", "team"),
                    unittest.mock.call(True, "apple.p8", "id", "team"),
                ])
        self.assertNotIn("private", logs.getvalue())

    def test_apns_alert_and_cached_authorization(self):
        sender = object.__new__(push.Apple)
        sender.url = "https://api.push.apple.com/3/device/"
        sender.http = Mock()
        sender.http.post.return_value.status_code = 200
        sender.key, sender.team_id, sender.key_id = b"key", "TEAM", "ID"
        sender.encode = Mock(return_value="signed")
        sender.renew_at = 0
        sender.send(APPLE)
        sender.send(APPLE)
        sender.encode.assert_called_once()
        call = sender.http.post.call_args
        self.assertEqual(call.args[0], sender.url + APPLE)
        self.assertEqual(call.kwargs["headers"]["authorization"], "bearer signed")
        self.assertEqual(call.kwargs["headers"]["apns-topic"], "org.familly.mdm.parent")
        self.assertEqual(call.kwargs["json"], {
            "kind": "install_request", "aps": {"alert": push.ALERT, "sound": "default"}
        })

    def test_provider_errors(self):
        unavailable = Mock(status_code=503, headers={"Retry-After": "120"})
        with self.assertRaises(push.Retry) as firebase:
            push.check_response(unavailable)
        self.assertEqual(firebase.exception.args[0], 120)
        with self.assertRaises(push.Retry) as apple:
            push.check_response(unavailable, apns=True)
        self.assertEqual(apple.exception.args[0], 900)
        with self.assertRaises(push.InvalidDevice):
            push.check_response(Mock(status_code=410), apns=True)
        response = Mock(status_code=404)
        response.json.return_value = {"reason": "Unregistered"}
        with self.assertRaises(push.InvalidDevice):
            push.check_response(response, apns=True)
        response.status_code = 401
        response.json.return_value = {"reason": "InvalidProviderToken"}
        with self.assertRaises(push.Rejected):
            push.check_response(response, apns=True)


if __name__ == "__main__":
    unittest.main()
