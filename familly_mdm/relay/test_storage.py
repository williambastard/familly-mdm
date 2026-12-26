import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import mock_open, patch

import families
import server


class StorageTest(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name).resolve()
        self.current = self.root / "volume" / "push.sqlite3"
        self.current.parent.mkdir()
        self.legacy = self.root / "data" / "push.sqlite3"
        self.legacy.parent.mkdir()
        for change in (
            patch.object(server, "SQLITE_DB", self.current),
            patch.object(server, "LEGACY_DB", self.legacy),
            patch.dict(os.environ, {
                "HOME": str(self.root),
                "FAMILLY_RELAY_DB": str(self.current),
                "FAMILLY_RELAY_REQUIRE_VOLUME": "1",
            }, clear=True),
        ):
            change.start()
            self.addCleanup(change.stop)

    def mounted(self, *mounts):
        contents = "overlay / overlay rw 0 0\n"
        for path, kind in mounts:
            contents += f"dev {path} {kind} rw 0 0\n"
        return patch("builtins.open", mock_open(read_data=contents))

    def test_refuse_temporary_filesystems_and_missing_volume(self):
        for mounts in [[], [(self.current.parent, "tmpfs")],
                       [(self.root, "ext4"), (self.current.parent, "ramfs")]]:
            with self.mounted(*mounts), self.assertRaisesRegex(ValueError, "volume"):
                server.database_path()
        for path in ["", " ", ":memory:"]:
            with patch.dict(os.environ, FAMILLY_RELAY_DB=path), self.assertRaises(ValueError):
                server.database_path()
        self.assertFalse(self.current.exists())

    def test_existing_volume_and_custom_path_are_preserved(self):
        self.legacy.touch()
        with self.mounted((self.legacy.parent, "ext4")):
            self.assertEqual(server.database_path(), self.legacy)
        with self.mounted((self.current.parent, "ext4")), self.assertRaisesRegex(ValueError, "Copiez"):
            server.database_path()
        custom = self.current.with_name("custom.db")
        with self.mounted((custom.parent, "xfs")), patch.dict(os.environ, FAMILLY_RELAY_DB=str(custom)):
            self.assertEqual(server.database_path(), custom)

    def test_local_default_is_a_private_file_outside_the_checkout(self):
        with patch.dict(os.environ, {"HOME": str(self.root)}, clear=True):
            path = server.database_path()
            self.assertEqual(path, self.root / ".local/share/familly-mdm/push.sqlite3")
            self.assertEqual(path.parent.stat().st_mode & 0o077, 0)

    def test_coolify_volume_keeps_registry_channels_messages_and_poll_alerts(self):
        route = families.ROUTE.fullmatch("/v1/families/" + "a" * 32)
        auth = families.AUTHORIZATION.fullmatch("FamillyParent " + "1" * 64)
        invite = families.AUTHORIZATION.fullmatch("FamillyJoin " + "2" * 64)
        key = {"publicKey": "K" * 43, "publicKeyTag": "3" * 64}
        data = dict(key, joinToken=invite[2], roster="encrypted", version=7)
        channel, device = "a" * 32, "b" * 32
        proof = "Familly " + "c" * 64
        with self.mounted((self.current.parent, "ext4")), patch.dict(
                os.environ, FAMILLY_RELAY_DB=str(self.legacy)):
            path = server.database_path()
        self.assertEqual(path, self.current)
        with server.Relay(("127.0.0.1", 0), database=path) as relay:
            boxes = relay.boxes
            self.assertEqual(boxes.families.handle(route, auth, data)[0], 201)
            self.assertTrue(boxes.authorize(channel, proof))
            self.assertEqual(boxes.register(channel, device, "redis:poll", {}), 204)
            self.assertEqual(boxes.put(channel + "/requests", "id", "opaque"), 204)
        self.assertFalse(self.legacy.exists())
        self.legacy.parent.rmdir()
        with self.mounted((self.current.parent, "ext4")):
            path = server.database_path()
        with server.Relay(("127.0.0.1", 0), database=path) as relay:
            boxes = relay.boxes
            boxes.expire()
            self.assertEqual(boxes.families.handle(route, invite, None), (200, key))
            self.assertEqual(boxes.families.handle(route, auth, None)[1]["version"], 7)
            self.assertFalse(boxes.authorize(channel, "Familly " + "d" * 64))
            self.assertTrue(boxes.authorize(channel, proof))
            self.assertEqual(boxes.get(channel + "/requests"), ["opaque"])
            self.assertEqual(boxes.poll(channel, device), "request")
            self.assertIsNone(boxes.poll(channel, device))
