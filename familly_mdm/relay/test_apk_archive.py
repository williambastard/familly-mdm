import hashlib
import json
import sqlite3
import tempfile
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPConnection
from pathlib import Path
from unittest.mock import patch

import apk_archive
from server import Relay


NOW = 1_800_000_000_000
FIRST = NOW - 10_000
REMOVED = NOW - 5_000
NEW = REMOVED + 1
SECRET = "a1" * 32
SLOT = hashlib.sha256(bytes.fromhex(SECRET)).hexdigest()[:32]
APPROVAL = "X-Familly-Approval"
REMOVAL = "X-Familly-Removed"


def release(number, version=1):
    return {"upload": f"{number:032x}", "chunks": 1, "version": version, "manifest": "YWJj"}


class ArchiveTest(unittest.TestCase):
    def setUp(self):
        self.relay = Relay(("127.0.0.1", 0))
        self.store = self.relay.archives
        self.store.clock = lambda: NOW / 1000
        thread = threading.Thread(target=self.relay.serve_forever, args=(0.01,))
        thread.start()
        self.addCleanup(self.relay.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(self.relay.shutdown)

    def call(self, method, part=None, body=None, issued=FIRST, removed=None, extra=None, channel=1):
        path = f"/v1/{channel:032x}/apks/{SLOT}"
        headers = {"Authorization": f"Familly {channel:064x}", "X-Familly-Archive": SECRET}
        if part is not None:
            path += f"/{part:032x}/0"
        if method == "PUT":
            headers["Content-Type"] = "application/octet-stream" if part is not None else "application/json"
        if issued is not None:
            headers[APPROVAL] = str(issued)
        if removed is not None:
            headers[REMOVAL] = str(removed)
        if isinstance(body, dict):
            body = json.dumps(body).encode()
        headers.update(extra or {})
        conn = HTTPConnection(*self.relay.server_address, timeout=5)
        try:
            conn.request(method, path, body=body, headers=headers)
            response = conn.getresponse()
            return response.status, response.read()
        finally:
            conn.close()

    def test_removal_purges_staging_history_and_publication_across_channels(self):
        for number, issued in ((1, None), (2, FIRST)):
            self.assertEqual(self.call("PUT", number, b"piece", issued)[0], 201)
            self.assertEqual(self.call("PUT", body=release(number, number), issued=issued)[0],
                             201 if number == 1 else 204)
        self.assertEqual(self.call("GET", 2, channel=2), (200, b"piece"))
        self.assertEqual(self.call("PUT", 3, b"staged", REMOVED)[0], 201)
        self.assertEqual(self.call("DELETE", removed=REMOVED, channel=2), (204, b""))
        for table in ("uploads", "pieces"):
            self.assertEqual(self.store.db.execute(f"SELECT count(*) FROM {table}").fetchone()[0], 0)
        for issued in (None, FIRST, REMOVED):
            self.assertEqual(self.call("GET", issued=issued)[0], 410)
            self.assertEqual(self.call("GET", 2, issued=issued)[0], 410)
            self.assertEqual(self.call("PUT", 4, b"stale", issued)[0], 410)
            self.assertEqual(self.call("PUT", body=release(3, 3), issued=issued)[0], 410)
        self.assertEqual(self.call("GET", issued=NEW)[0], 404)

    def test_delayed_delete_and_replay_preserve_newer_approval(self):
        self.assertEqual(self.call("PUT", 1, b"new", NEW)[0], 201)
        self.assertEqual(self.call("PUT", 1, b"new", FIRST)[0], 409)
        self.assertEqual(self.call("PUT", body=release(1), issued=FIRST)[0], 409)
        self.assertEqual(self.call("DELETE", removed=REMOVED), (204, b""))
        self.assertEqual(self.call("PUT", body=release(1), issued=NEW)[0], 201)
        for removed in (REMOVED, REMOVED - 1):
            self.assertEqual(self.call("DELETE", removed=removed), (204, b""))
            self.assertEqual(self.call("GET", issued=REMOVED)[0], 410)
            self.assertEqual(self.call("GET", 1, issued=NEW + 1, channel=2), (200, b"new"))
        self.assertEqual(self.call("DELETE", issued=NEW, removed=NOW)[0], 204)
        self.assertEqual(self.call("GET", issued=NEW)[0], 410)

    def test_delete_while_request_is_in_flight(self):
        received, resume = threading.Event(), threading.Event()
        put = self.store.put_chunk

        def delayed(*args, **kwargs):
            received.set()
            self.assertTrue(resume.wait(3))
            return put(*args, **kwargs)

        with patch.object(self.store, "put_chunk", delayed), ThreadPoolExecutor(1) as pool:
            pending = pool.submit(self.call, "PUT", 1, b"late")
            try:
                self.assertTrue(received.wait(3))
                self.assertEqual(self.call("DELETE", removed=REMOVED)[0], 204)
            finally:
                resume.set()
            self.assertEqual(pending.result()[0], 410)
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM pieces").fetchone()[0], 0)

    def test_failed_delete_rolls_back_both_marker_and_chunks(self):
        self.assertEqual(self.call("PUT", 1, b"piece")[0], 201)
        self.assertEqual(self.call("PUT", body=release(1))[0], 201)
        with self.store.lock:
            self.store.db.executescript("""
                CREATE TEMP TRIGGER blocked BEFORE DELETE ON pieces
                BEGIN SELECT RAISE(ABORT, 'simulated failure'); END;
            """)
        self.assertEqual(self.call("DELETE", removed=REMOVED)[0], 503)
        self.assertEqual(self.call("GET", 1), (200, b"piece"))
        with self.store.lock:
            self.store.db.execute("DROP TRIGGER blocked")
        self.assertEqual(self.call("DELETE", removed=REMOVED)[0], 204)
        self.assertEqual(self.call("GET", 1)[0], 410)

    @patch("apk_archive.shutil.disk_usage")
    def test_disk_reserve_covers_deleting_a_whole_slot(self, usage):
        self.store.directory = Path(".")
        usage.return_value.free = 128 * apk_archive.MIB + 49
        self.assertEqual(self.call("PUT", 1, b"x" * 10)[0], 201)
        self.assertEqual(self.call("PUT", body=release(1))[0], 201)
        self.assertEqual(self.call("PUT", 2, b"x" * 10)[0], 507)
        usage.return_value.free += 1
        self.assertEqual(self.call("PUT", 2, b"x" * 10)[0], 201)
        self.assertEqual(self.call("DELETE", removed=REMOVED)[0], 204)

    def test_headers_auth_and_body_are_required_only_as_specified(self):
        self.assertEqual(self.call("PUT", 1, b"piece", None)[0], 201)
        self.assertEqual(self.call("PUT", body=release(1), issued=None)[0], 201)
        self.assertEqual(self.call("DELETE", 1, removed=REMOVED)[0], 405)
        self.assertEqual(self.call("DELETE", body=b"data", removed=REMOVED)[0], 400)
        self.assertEqual(self.call("DELETE", removed=REMOVED, extra={"Authorization": "Familly " + "b"*64})[0], 401)
        self.assertEqual(self.call("DELETE", removed=REMOVED, extra={"X-Familly-Archive": "b"*64})[0], 403)
        for issued, removed in ((None, REMOVED), (FIRST, None), (NEW, REMOVED), (FIRST, NOW + 300_001),
                                (FIRST, "1e13"), (0, NOW)):
            self.assertEqual(self.call("DELETE", issued=issued, removed=removed)[0], 400)
        for field in (APPROVAL, REMOVAL):
            self.assertEqual(self.call("DELETE", removed=REMOVED, extra={field.lower(): str(REMOVED)})[0], 400)
        for issued in (0, "01", "-1", "abc", NOW + 300_001):
            self.assertEqual(self.call("GET", issued=issued)[0], 400)
            self.assertEqual(self.call("PUT", 2, b"x", issued)[0], 400)
        self.assertEqual(self.call("GET", 1, issued=None), (200, b"piece"))
        self.assertEqual(self.call("DELETE", removed=NOW + 300_000)[0], 204)

    @patch.object(apk_archive, "MAX_TRACKED_SLOTS", 2)
    def test_reserved_capacity_for_deleting_an_existing_slot(self):
        self.assertEqual(self.store.put_chunk(SLOT, "1"*32, 0, b"partial", FIRST), 201)
        self.assertEqual(self.store.delete("b"*32, FIRST, REMOVED), 204)
        self.assertEqual(self.store.delete("c"*32, FIRST, REMOVED), 429)
        self.assertEqual(self.store.put_chunk("c"*32, "1"*32, 0, b"x", NEW), 429)
        self.assertEqual(self.store.delete(SLOT, FIRST, REMOVED), 204)
        self.assertEqual(self.store.delete(SLOT, FIRST, REMOVED), 204)
        self.assertEqual(self.store.put_chunk(SLOT, "2"*32, 0, b"new", NEW), 201)
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM revocations").fetchone()[0], 2)


class ArchiveMigrationTest(unittest.TestCase):
    def test_old_approval_defaults_to_zero_and_revocation_survives_restart(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "relay.db"
            db = sqlite3.connect(str(path) + ".archives")
            db.executescript("""
                CREATE TABLE uploads (
                    slot TEXT NOT NULL, upload TEXT NOT NULL, started REAL NOT NULL,
                    size INTEGER NOT NULL, version INTEGER, publication BLOB,
                    PRIMARY KEY(slot,upload)
                ) WITHOUT ROWID;
            """)
            db.execute("INSERT INTO uploads VALUES(?,?,?,?,?,?)", (SLOT, "1"*32, 1, 0, 1, b"{}"))
            db.commit()
            db.close()
            store = apk_archive.Archives(path, lambda: NOW / 1000)
            try:
                self.assertEqual(store.get(SLOT, None, None), b"{}")
                self.assertEqual(store.db.execute("SELECT issued FROM uploads").fetchone()[0], 0)
                self.assertEqual(store.delete(SLOT, FIRST, REMOVED), 204)
            finally:
                store.close()
            store = apk_archive.Archives(path, lambda: NOW / 1000)
            try:
                with self.assertRaises(apk_archive.Revoked):
                    store.get(SLOT, None, None, FIRST)
                self.assertIsNone(store.get(SLOT, None, None, NEW))
                self.assertEqual(store.db.execute("PRAGMA quick_check").fetchall(), [("ok",)])
            finally:
                store.close()
