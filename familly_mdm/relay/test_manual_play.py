import unittest
from unittest.mock import Mock

from android_management import AndroidManagement, ManagementError, policy_target


class ManualPlayTest(unittest.TestCase):
    device = "enterprises/id/devices/phone"
    policy = "enterprises/id/policies/phone"
    package = "org.example.game"

    def setUp(self):
        self.client = AndroidManagement.__new__(AndroidManagement)
        self.client.device_for_policy = Mock()
        self.client._request = Mock()
        self.companion = {
            "packageName": "org.familly.mdm",
            "installType": "FORCE_INSTALLED",
            "managedConfiguration": {
                "famillyManagedPlay": True,
                "famillyManagedPlayTarget": policy_target(self.policy),
            },
        }

    def policy_with(self, *apps):
        return {"name": self.policy, "applications": [self.companion, *apps]}

    def allow(self):
        self.client.allow_install(self.device, self.policy, self.package)

    def test_only_requested_app_becomes_available_and_retries_do_not_install(self):
        other = {"packageName": "org.example.other", "installType": "BLOCKED"}
        available = {"packageName": self.package, "installType": "AVAILABLE"}
        saved = self.policy_with(other, available)
        self.client._request.side_effect = [self.policy_with(other), saved, saved]
        self.allow()
        self.client.device_for_policy.assert_called_once_with(self.policy, expected=self.device)
        self.allow()
        calls = self.client._request.call_args_list
        self.assertEqual([call.args[0] for call in calls], ["GET", "PATCH", "GET"])
        self.assertEqual(calls[1].args[1], self.policy)
        self.assertEqual(calls[1].kwargs["json"], {"applications": [self.companion, other, available]})

    def test_does_not_override_an_existing_policy(self):
        for mode in ("BLOCKED", "FORCE_INSTALLED", "PREINSTALLED"):
            with self.subTest(mode=mode):
                self.client._request.reset_mock()
                self.client._request.return_value = self.policy_with(
                    {"packageName": self.package, "installType": mode}
                )
                with self.assertRaisesRegex(ManagementError, "install_conflict"):
                    self.allow()
                self.client._request.assert_called_once()
