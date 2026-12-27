import hmac
import unittest
from email.message import Message
from unittest.mock import Mock

from android_management import policy_target
from managed_play import Binding, ManagedPlay, Rejected
from server import Mailboxes


class GroupApprovalTest(unittest.TestCase):
    channel = "b" * 32
    identifier = "123456781234423482341234567890ab"
    binding = Binding("enterprises/id/devices/tablet", "enterprises/id/policies/tablet", b"b" * 32)
    package = "org.example.game"
    answer = f"F1.{channel}." + "a" * 80
    box = channel + "/answers"

    def setUp(self):
        self.client = Mock()
        self.managed = ManagedPlay({self.channel: self.binding}, self.client)
        self.boxes = Mailboxes(clock=lambda: 1800000000, managed=self.managed)
        self.addCleanup(self.boxes.db.close)

    def verify(self, group, policy=None, package=None, legacy=False):
        headers = Message()
        purpose = "managed-play/group/v2" if group else "managed-play/v2"
        if legacy:
            purpose = purpose.replace("/v2", "/v1")
        issued = "1800000000000"
        payload = "\n".join((purpose, self.channel, self.identifier,
                             policy_target(policy or self.binding.policy), self.package, issued, self.answer))
        headers["X-Familly-Issued"] = issued
        headers["X-Familly-Package"] = package or self.package
        headers["X-Familly-Proof"] = hmac.digest(self.binding.key, payload.encode(), "sha256").hex()
        return self.managed.verify(self.channel, self.identifier, headers, self.answer)

    def test_install_commands_and_manual_approvals_are_not_interchangeable(self):
        for group in (True, False):
            with self.assertRaises(Rejected):
                self.verify(group, legacy=True)

    def test_only_explicit_companion_approval_is_applied_once_without_tablet_request(self):
        self.assertEqual(self.boxes.put(self.box, self.identifier, self.answer, self.verify(False)), 422)
        for _ in range(2):
            self.assertEqual(self.boxes.put(self.box, self.identifier, self.answer, self.verify(True)), 204)
        self.assertTrue(self.managed.deliver_one())
        self.assertFalse(self.managed.deliver_one())
        self.client.allow_install.assert_called_once_with(self.binding.device, self.binding.policy, self.package)
        self.assertEqual(self.managed.status(self.channel, self.identifier), "applied")

    def test_rejects_mismatched_policy_package_and_existing_request(self):
        with self.assertRaises(Rejected):
            self.verify(True, policy="enterprises/id/policies/a52")
        with self.assertRaises(Rejected):
            self.verify(True, package="org.example.other")
        self.boxes.put(self.channel + "/requests", self.identifier, "request")
        self.assertEqual(self.boxes.put(self.box, self.identifier, self.answer, self.verify(True)), 409)
        self.assertFalse(self.managed.deliver_one())
        self.assertEqual(self.boxes.put(self.box, self.identifier, self.answer, self.verify(False)), 204)
        self.assertTrue(self.managed.deliver_one())
