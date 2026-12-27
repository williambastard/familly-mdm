import hashlib
import io
import json
import tempfile
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr
from http.client import HTTPConnection
from pathlib import Path
from unittest.mock import patch

import families
from server import Relay


FAMILY = "/v1/families/" + "a" * 32
ROSTER = FAMILY + "/roster"
FIRST = "a1" * 16
SECOND = "a2" * 16
JOIN = FAMILY + "/joins/" + FIRST
PARENT_TOKEN = "01" * 32
JOIN_TOKEN = "02" * 32
PARENT = "FamillyParent " + PARENT_TOKEN
APPLICANT = "FamillyJoin " + JOIN_TOKEN
GLOBAL = "03" * 32
KEY = {"publicKey": "A" * 43, "publicKeyTag": "04" * 32}
CREATE = {**KEY, "joinToken": JOIN_TOKEN, "roster": "initial_-vo"}
UPDATE = {"version": 1, "roster": "changed", "decisions": []}
SUBMIT = {"payload": "ciphertext"}
ACCEPT = {"id": FIRST, "reply": "accepted_ciphertext"}


class FamilyTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.database = Path(directory.name) / "relay.db"
        self.start()
        self.addCleanup(self.stop)

    def start(self):
        self.server = Relay(("127.0.0.1", 0), GLOBAL, database=self.database)
        self.worker = threading.Thread(target=self.server.serve_forever, args=(0.02,))
        self.worker.start()

    def stop(self):
        self.server.shutdown()
        self.worker.join()
        self.server.server_close()

    def request(self, method="GET", path=FAMILY, auth=PARENT, data=None, headers=None):
        headers = {"Content-Type": "application/json; charset=utf-8", **(headers or {})}
        if auth:
            headers["Authorization"] = auth
        if data is not None and not isinstance(data, bytes):
            data = json.dumps(data).encode("utf-8")
        connection = HTTPConnection(*self.server.server_address, timeout=3)
        try:
            connection.request(method, path, data, headers)
            response = connection.getresponse()
            self.assertEqual(response.getheader("Cache-Control"), "no-store")
            body = response.read()
            self.assertEqual(bool(body), response.status == 200)
            return response.status, json.loads(body) if body else None
        finally:
            connection.close()

    def create(self):
        self.assertEqual(self.request("PUT", data=CREATE), (201, None))

    def test_authentication_scope_and_no_plaintext_credentials_or_logging(self):
        logs = io.StringIO()
        with redirect_stderr(logs):
            self.assertEqual(self.request(auth=APPLICANT)[0], 404)
            self.create()
            self.assertEqual(self.request("PUT", data=CREATE)[0], 409)
            self.assertEqual(self.request(auth=APPLICANT), (200, KEY))
            self.assertEqual(self.request(), (200, {
                **KEY, "version": 1, "roster": CREATE["roster"], "pending": [], "appSync": False,
            }))
            for invalid in [None, "Bearer " + GLOBAL, "Familly " + PARENT_TOKEN,
                            "FamillyParent " + JOIN_TOKEN, "FamillyJoin " + PARENT_TOKEN,
                            "FamillyParent " + "A" * 64, PARENT[:-1], PARENT + "x"]:
                self.assertEqual(self.request(auth=invalid), (401, None))
            self.assertEqual(self.request("PUT", FAMILY, APPLICANT, CREATE)[0], 403)
            self.assertEqual(self.request("PUT", ROSTER, APPLICANT, UPDATE)[0], 403)
            self.assertEqual(self.request("PUT", JOIN, PARENT, SUBMIT)[0], 403)
            self.assertEqual(self.request(path=JOIN, auth=APPLICANT)[0], 404)
        self.assertEqual(logs.getvalue(), "")
        contents = self.database.read_bytes()
        for token in [PARENT_TOKEN, JOIN_TOKEN, GLOBAL]:
            self.assertNotIn(token.encode(), contents)

    def test_enrollment_retries_decisions_and_restart(self):
        self.create()
        other = FAMILY + "/joins/" + SECOND
        for path in [JOIN, other, JOIN]:
            self.assertEqual(self.request("PUT", path, APPLICANT, SUBMIT)[0], 204)
        self.assertEqual(self.request("PUT", JOIN, APPLICANT, {"payload": "edited"})[0], 409)
        self.assertEqual(self.request(path=JOIN, auth=APPLICANT), (200, {"reply": None}))
        self.assertEqual(self.request()[1]["pending"], [
            {"id": FIRST, **SUBMIT}, {"id": SECOND, **SUBMIT}
        ])
        batch = {**UPDATE, "decisions": [ACCEPT, {"id": SECOND, "reply": "denied"}]}
        self.assertEqual(self.request("PUT", ROSTER, data=batch)[0], 204)
        self.stop()
        self.start()
        self.assertEqual(self.request("PUT", JOIN, APPLICANT, SUBMIT)[0], 204)
        self.assertEqual(self.request(path=JOIN, auth=APPLICANT), (200, {"reply": ACCEPT["reply"]}))
        self.assertEqual(self.request(path=other, auth=APPLICANT), (200, {"reply": "denied"}))
        self.assertEqual(self.request(), (200, {
            **KEY, "version": 2, "roster": UPDATE["roster"], "pending": [], "appSync": False,
        }))
        self.assertEqual(self.request(auth=APPLICANT), (200, KEY))
        self.assertEqual(self.request("PUT", ROSTER, data={**batch, "version": 2})[0], 409)

    def test_late_tablet_reads_only_its_group_after_restart_and_mailbox_expiry(self):
        route = families.APPS_ROUTE
        phone, tablet, other = ("FamillyApps " + c * 64 for c in "456")
        def member(auth):
            return hashlib.sha256(bytes.fromhex(auth.split()[1])).hexdigest()

        self.create()
        grants = {member(phone): {"group": FIRST, "grant": "phone"},
                  member(other): {"group": SECOND, "grant": "other"}}
        self.assertEqual(self.request("PUT", FAMILY + "/apps", data={
            "version": 1, "appSync": grants})[0], 204)
        self.assertEqual(self.request("PUT", route, phone, {"grant": "phone", "catalog": "private"})[0], 204)
        self.assertEqual(self.request(path=route, auth=tablet)[0], 404)
        self.assertEqual(self.request(path=route, auth=other)[1]["catalogs"], {})
        self.assertEqual(self.request(path=route, auth=PARENT)[0], 401)
        self.assertEqual(self.request(path=FAMILY, auth=phone)[0], 401)
        self.assertEqual(self.request("PUT", route, other, {"grant": "phone", "catalog": "bad"})[0], 409)
        self.stop()
        self.start()
        grants[member(tablet)] = {"group": FIRST, "grant": "tablet"}
        grants[member(phone)]["grant"] = "renewed"
        with patch.object(self.server.boxes.families, "clock",
                          return_value=self.server.boxes.clock() + 8 * 86400):
            self.assertEqual(self.request("PUT", ROSTER, data={**UPDATE, "appSync": grants})[0], 204)
            self.assertEqual(self.request(path=route, auth=tablet), (200, {
                "grant": "tablet", "catalogs": {member(phone): "private"}}))
            self.assertEqual(self.request("PUT", route, phone, {"grant": "phone", "catalog": "stale"})[0], 409)
            self.assertEqual(self.request("PUT", FAMILY + "/apps", data={
                "version": 1, "appSync": {}})[0], 409)
            grants.pop(member(tablet))
            grants[member(phone)]["group"] = SECOND
            self.assertEqual(self.request("PUT", ROSTER, data={
                **UPDATE, "version": 2, "appSync": grants})[0], 204)
            self.assertEqual(self.request(path=route, auth=tablet)[0], 404)
            self.assertEqual(self.request(path=route, auth=other)[1]["catalogs"], {})
            self.assertEqual(self.request("PUT", ROSTER, data={**UPDATE, "version": 3})[0], 204)
            self.assertEqual(self.request(path=route, auth=phone)[0], 404)

    def test_shared_devices_use_separate_profiles_without_consuming_device_slots(self):
        # Ten tablets, each used by the same ten children, have ten
        # directory entries and one catalog per (tablet, child) pair.
        devices = {f"{i:064x}": {"group": f"{i:032x}", "directory": True, "grant": "device"}
                   for i in range(10)}
        profiles = {f"{i:064x}": {"group": f"{i % 10 + 10:032x}", "profile": True, "grant": "profile"}
                    for i in range(10, 110)}
        for invalid in [profiles, {**devices, f"{0:064x}": {**devices[f"{0:064x}"], "profile": True}},
                        {**devices, **profiles, f"{110:064x}": profiles[f"{10:064x}"]}]:
            self.assertEqual(self.request("PUT", data={**CREATE, "appSync": invalid})[0], 400)
        self.assertEqual(self.request("PUT", data={**CREATE, "appSync": {**devices, **profiles}})[0], 201)

    def test_malformed_catalog_membership_does_not_change_the_roster(self):
        self.create()
        for invalid in [None, [], {"x": {}}, {"0"*64: {"group": FIRST, "grant": ""}},
                        {f"{i:064x}": {"group": FIRST, "grant": "X"} for i in range(11)}]:
            self.assertEqual(self.request("PUT", ROSTER, data={**UPDATE, "appSync": invalid})[0], 400)
        self.assertEqual(self.request()[1]["version"], 1)

    def test_enrollment_is_scoped_to_its_family(self):
        self.create()
        other = "/v1/families/" + "b" * 32
        self.assertEqual(self.request("PUT", other, data=CREATE)[0], 201)
        self.assertEqual(self.request("PUT", JOIN, APPLICANT, SUBMIT)[0], 204)
        self.assertEqual(self.request(path=other)[1]["pending"], [])
        self.assertEqual(self.request(path=other + "/joins/" + FIRST, auth=APPLICANT)[0], 404)
        self.assertEqual(self.request("PUT", other + "/roster", data={
            **UPDATE, "decisions": [ACCEPT]
        })[0], 409)
        self.assertEqual(self.request(path=JOIN, auth=APPLICANT), (200, {"reply": None}))

    def test_invalid_batch_rolls_back_and_concurrent_parents_use_compare_and_swap(self):
        self.create()
        self.assertEqual(self.request("PUT", JOIN, APPLICANT, SUBMIT)[0], 204)
        for item, status in [(ACCEPT, 409), (dict(ACCEPT, id=SECOND), 409),
                             (dict(ACCEPT, reply="X" * 8193), 400), (None, 400)]:
            data = {**UPDATE, "decisions": [ACCEPT, item]}
            self.assertEqual(self.request("PUT", ROSTER, data=data)[0], status)
            self.assertEqual(self.request()[1]["version"], 1)
            self.assertEqual(self.request(path=JOIN, auth=APPLICANT), (200, {"reply": None}))
        barrier = threading.Barrier(2)

        def compete(value):
            batch = {**UPDATE, "roster": value, "decisions": [{"id": FIRST, "reply": value}]}
            barrier.wait(timeout=2)
            return self.request("PUT", ROSTER, data=batch)[0], value

        with ThreadPoolExecutor(2) as executor:
            outcomes = dict(executor.map(compete, ["denied", ACCEPT["reply"]]))
        self.assertEqual(set(outcomes), {204, 409})
        self.assertEqual(self.request(path=JOIN, auth=APPLICANT), (200, {"reply": outcomes[204]}))
        self.assertEqual(self.request()[1]["roster"], outcomes[204])
        self.assertEqual(self.request("PUT", ROSTER, data=UPDATE)[0], 409)
        self.assertEqual(self.request("PUT", ROSTER, data={**UPDATE, "version": 2})[0], 204)
        self.assertEqual(self.request()[1]["version"], 3)

    def test_malformed_input_and_limits(self):
        for body in [b"{}", b"null", b"[1]", b"\xff", b'{"a":1,"a":2}',
                     dict(CREATE, joinToken=PARENT_TOKEN), dict(CREATE, publicKey="a" * 42),
                     dict(CREATE, publicKeyTag="g" * 64), dict(CREATE, roster="x" * 65537),
                     dict(CREATE, roster="x="), dict(CREATE, extra=5), dict(CREATE, roster=""),
                     dict(CREATE, version=True), dict(CREATE, version=0),
                     dict(CREATE, version=2**63), dict(CREATE, version=1.5)]:
            self.assertEqual(self.request("PUT", data=body)[0], 400)
        # The relay rejects the declared length before reading any bytes.
        # Sending a large body races the server closing the connection.
        oversized = {"Content-Length": str(families.MAX_JSON + 1)}
        self.assertEqual(self.request("PUT", headers=oversized)[0], 413)
        self.assertEqual(self.request("PUT", data=CREATE, headers={"Content-Type": "text/plain"})[0], 415)
        self.assertEqual(self.request("GET", data=CREATE)[0], 400)
        self.assertEqual(self.request("POST")[0], 405)
        self.assertEqual(self.request("DELETE")[0], 405)
        self.assertEqual(self.request(path=ROSTER)[0], 405)
        for path in [FAMILY[:-1], FAMILY + "?token=x", JOIN + "a", FAMILY[:-1] + "A"]:
            self.assertEqual(self.request(path=path)[0], 404)
        self.assertEqual(self.request("PUT", data=dict(CREATE, roster="x" * 65536))[0], 201)
        for data in [dict(UPDATE, version=True), dict(UPDATE, version=1.0), dict(UPDATE, decisions={}),
                     dict(UPDATE, decisions=[ACCEPT] * 17), dict(UPDATE, roster=[])]:
            self.assertEqual(self.request("PUT", ROSTER, data=data)[0], 400)
        for payload in [None, "", "a=", "!", [], "x" * 8193]:
            self.assertEqual(self.request("PUT", JOIN, APPLICANT, {"payload": payload})[0], 400)
        self.assertEqual(self.request("PUT", JOIN, APPLICANT, {"payload": "x" * 8192})[0], 204)

    def test_capacity_and_expiry(self):
        clock = self.server.boxes.families.clock
        now = clock()
        with patch.object(self.server.boxes.families, "clock", return_value=now) as fake_time:
            self.create()
            with patch.object(families, "MAX_FAMILIES", 1):
                self.assertEqual(self.request("PUT", FAMILY[:-1] + "b", data=CREATE)[0], 429)
            self.assertEqual(self.request("PUT", JOIN, APPLICANT, SUBMIT)[0], 204)
            second = FAMILY + "/joins/" + SECOND
            for bound in ["MAX_PENDING", "MAX_FAMILY_JOINS", "MAX_JOINS"]:
                with patch.object(families, bound, 1):
                    self.assertEqual(self.request("PUT", second, APPLICANT, SUBMIT)[0], 429)
                    self.assertEqual(self.request("PUT", JOIN, APPLICANT, SUBMIT)[0], 204)
            fake_time.return_value = now + families.JOIN_TTL
            self.assertEqual(self.request(path=JOIN, auth=APPLICANT)[0], 404)
            self.assertEqual(self.request("PUT", second, APPLICANT, SUBMIT)[0], 204)
            fake_time.return_value = now + families.FAMILY_TTL
            self.assertEqual(self.request()[0], 404)

    def test_shared_time(self):
        members = ["11" * 32, "22" * 32, "33" * 32]
        plan = {"id": FIRST, "school": [1] * 7, "holiday": [2] * 7, "mode": "school"}
        grants = {hashlib.sha256(bytes.fromhex(key)).hexdigest(): {
            "group": FIRST, "grant": "sealed", "time": plan} for key in members}
        self.assertEqual(self.request("PUT", data={**CREATE, "appSync": grants})[0], 201)

        def spend(key, active=True, lease="", unused=0):
            return self.request("PUT", families.TIME_ROUTE, "FamillyApps " + key, {
                "active": active, "lease": lease, "unused": unused})[1]

        with ThreadPoolExecutor(max_workers=3) as pool:
            receipts = list(pool.map(spend, members))
        self.assertEqual(sorted(r["credit"] for r in receipts), [0, 30000, 30000])
        phone = next(i for i, r in enumerate(receipts) if r["credit"])
        self.assertEqual(self.request()[1]["budgets"][FIRST]["charged"], 60000)
        self.stop()
        self.start()
        self.assertEqual(spend(members[phone], False, receipts[phone]["lease"], 15000)["remaining"], 15000)
        self.assertEqual(spend(members[phone], False, receipts[phone]["lease"], 15000)["remaining"], 15000)
        self.assertEqual(spend(members[(phone+1)%3])["credit"], 15000)
        # Replacing a catalog key or changing a plan never resets today's time.
        for item in grants.values():
            item["group"] = SECOND
        plan["mode"] = "holiday"
        self.assertEqual(self.request("PUT", ROSTER, data={**UPDATE, "appSync": grants})[0], 204)
        self.assertEqual(spend(members[phone])["remaining"], 60000)
        self.assertEqual(spend("55"*32), {"assigned": 0})
        self.assertEqual(self.request("PUT", families.TIME_ROUTE, PARENT, {})[0], 401)
        self.assertEqual(self.request("PUT", families.TIME_ROUTE, "FamillyApps "+members[0], {
            "active": True, "lease": "", "unused": -1})[0], 400)

    def test_only_parent_can_reset_current_child_and_old_leases_cannot_be_refunded(self):
        reset = FAMILY + "/time-reset"
        keys = ["11" * 32, "22" * 32, "33" * 32]
        grants = {hashlib.sha256(bytes.fromhex(key)).hexdigest(): {
            "group": child, "grant": "sealed",
            "time": {"id": child, "school": [1] * 7, "holiday": [2] * 7, "mode": "school"}}
            for key, child in zip(keys, [FIRST, FIRST, SECOND])}
        self.assertEqual(self.request("PUT", data={**CREATE, "appSync": grants})[0], 201)

        def reserve(index, token=""):
            return self.request("PUT", families.TIME_ROUTE, "FamillyApps " + keys[index], {
                "active": True, "lease": token, "unused": 30000 if token else 0})[1]

        old = [reserve(i) for i in range(3)]
        before = self.request()[1]
        command = {"child": FIRST, "version": 1, "renewAt": old[0]["renewAt"]}
        self.assertEqual(self.request(path=reset)[0], 405)
        self.assertEqual(self.request("PUT", reset, APPLICANT, command)[0], 403)
        self.assertEqual(self.request("PUT", reset, "FamillyApps " + keys[0], command)[0], 401)
        self.assertEqual(self.request("PUT", reset, "FamillyParent " + JOIN_TOKEN, command)[0], 401)
        for invalid in [{"version": True}, {"child": None}, {"minutes": 60}, {"renewAt": "tomorrow"}]:
            self.assertEqual(self.request("PUT", reset, data={**command, **invalid})[0], 400)
        for stale in [{"version": 2}, {"child": "b" * 32}, {"renewAt": command["renewAt"] - 1}]:
            self.assertEqual(self.request("PUT", reset, data={**command, **stale})[0], 409)
        self.assertEqual(self.request()[1], before)
        self.assertEqual(self.request("PUT", reset, data=command), (204, None))
        self.stop()
        self.start()
        before["budgets"][FIRST]["charged"] = 0
        self.assertEqual(self.request()[1], before)
        self.assertEqual(reserve(0, old[0]["lease"])["remaining"], 60000)
        self.assertEqual(reserve(1, old[1]["lease"])["remaining"], 30000)
        self.assertEqual(reserve(2, old[2]["lease"])["remaining"], 60000)

    def test_midnight_and_reassignment_do_not_mix_children_or_days(self):
        auth = "FamillyApps " + "11" * 32
        member = hashlib.sha256(bytes.fromhex("11" * 32)).hexdigest()
        plan = {"id": FIRST, "school": [0] * 7, "holiday": [4] * 7,
                "mode": "dates", "from": "2026-03-29", "until": "2026-03-29"}
        entry = {"group": FIRST, "grant": "sealed", "time": plan}
        grants = {member: entry}
        midnight = families.datetime(2026, 3, 30, tzinfo=families.ZONE).timestamp()

        def reserve(lease="", unused=0):
            return self.request("PUT", families.TIME_ROUTE, auth, {
                "active": True, "lease": lease, "unused": unused})[1]

        # The background cleanup and the request handler must see the same day.
        with patch.object(self.server.boxes, "clock", return_value=midnight - 10) as clock, \
                patch.object(self.server.boxes.families, "clock", clock):
            self.assertEqual(self.request("PUT", data={**CREATE, "appSync": grants})[0], 201)
            before = reserve()
            self.assertEqual((before["minutes"], before["credit"]), (4, 10000))
            clock.return_value = midnight
            after = reserve(before["lease"], 10000)
            self.assertEqual((after["credit"], after["remaining"]), (0, 0))
            self.assertEqual(self.request()[1]["budgets"][FIRST]["charged"], 0)
            plan.update(id=SECOND, school=[3] * 7)
            entry["group"] = SECOND
            self.assertEqual(self.request("PUT", ROSTER, data={**UPDATE, "appSync": grants})[0], 204)
            reassigned = reserve(before["lease"], 10000)
            self.assertEqual((reassigned["id"], reassigned["remaining"]), (SECOND, 180000))
            self.assertEqual(self.request()[1]["budgets"][SECOND]["charged"], 30000)

    def test_live_time_is_scoped_and_wakes_parent_and_peer_on_transitions(self):
        parent = FAMILY + "/time-live"
        child = "/v1/families/time-live"
        keys = ["11" * 32, "22" * 32, "33" * 32]
        devices = ["FamillyApps " + key for key in keys]
        grants = {hashlib.sha256(bytes.fromhex(key)).hexdigest(): {
            "group": group, "grant": "sealed",
            "time": {"id": group, "school": [5] * 7, "holiday": [2] * 7, "mode": "school"}}
            for key, group in zip(keys, [FIRST, FIRST, SECOND])}
        registry = self.server.boxes.families
        now = families.datetime(2027, 1, 4, 12, tzinfo=families.ZONE).timestamp()

        def reserve(index, active=True, lease="", unused=0):
            return self.request("PUT", families.TIME_ROUTE, devices[index], {
                "active": active, "lease": lease, "unused": unused})[1]

        with patch.object(self.server.boxes, "clock", return_value=now) as clock, \
                patch.object(registry, "clock", clock), ThreadPoolExecutor(2) as pool:
            self.assertEqual(self.request("PUT", data={**CREATE, "appSync": grants})[0], 201)
            self.assertEqual(self.request(path=parent, auth=APPLICANT)[0], 403)
            self.assertEqual(self.request(path=parent, auth=devices[0])[0], 401)
            self.assertEqual(self.request(path=parent, auth="FamillyParent " + JOIN_TOKEN)[0], 401)
            self.assertEqual(self.request(path=child)[0], 401)
            self.assertEqual(self.request(path=child, auth="FamillyApps " + "ff" * 32)[0], 404)
            self.assertEqual(self.request("PUT", parent, data={})[0], 405)
            self.assertEqual(self.request(path=parent + "/bad")[0], 404)
            initial = self.request(path=parent)[1]
            self.assertEqual(initial["serverTime"], int(now * 1000))
            self.assertGreaterEqual(initial["waitedMs"], 0)
            self.assertEqual(initial["budgets"][FIRST]["running"], [])
            waiting = threading.Event()
            wait = registry.time_changed.wait

            def entered(delay):
                waiting.set()
                return wait(delay)

            with patch.object(registry.time_changed, "wait", side_effect=entered):
                read = pool.submit(self.request, path=parent + "/" + initial["revision"])
                self.assertTrue(waiting.wait(1))
                phone = reserve(0)
                started = read.result(timeout=1)[1]
            self.assertEqual(started["budgets"][FIRST]["running"], [30000])
            self.assertEqual(started["budgets"][SECOND]["running"], [])
            self.assertNotIn(phone["lease"], json.dumps(started))
            sibling = self.request(path=child, auth=devices[2])[1]
            self.assertEqual(set(sibling), {"revision"})
            wake = pool.submit(self.request, path=child + "/" + phone["watch"], auth=devices[0])
            clock.return_value += 3
            tablet = reserve(1)
            self.assertEqual(tablet["peers"], [27000])
            self.assertNotEqual(wake.result(timeout=1)[1]["revision"], phone["watch"])
            self.assertEqual(self.request(path=child, auth=devices[2])[1], sibling)
            clock.return_value += 2
            both = self.request(path=parent + "/" + started["revision"])[1]
            self.assertEqual(both["budgets"][FIRST]["running"], [25000, 28000])
            self.assertEqual(both["budgets"][FIRST]["charged"], 60000)
            # A phone renewal must not trigger the tablet to renew in turn.
            phone = reserve(0, True, phone["lease"], 25000)
            self.assertEqual(self.request(path=child, auth=devices[1])[1]["revision"], tablet["watch"])
            reserve(0, False, phone["lease"], 30000)
            paused = self.request(path=parent + "/" + both["revision"])[1]
            self.assertEqual(paused["budgets"][FIRST]["running"], [28000])
            self.assertEqual(paused["budgets"][FIRST]["charged"], 35000)
            self.assertNotEqual(self.request(path=child, auth=devices[1])[1]["revision"], tablet["watch"])
            clock.return_value += 31
            ended = self.request(path=parent)[1]
            self.assertEqual(ended["budgets"][FIRST]["running"], [])
            self.assertEqual(ended["budgets"][FIRST]["charged"], 35000)
            watch = self.request(path=child, auth=devices[1])[1]["revision"]
            command = {"child": FIRST, "version": 1, "renewAt": tablet["renewAt"]}
            self.assertEqual(self.request("PUT", FAMILY + "/time-reset", data=command)[0], 204)
            self.assertNotEqual(self.request(path=child + "/" + watch, auth=devices[1])[1]["revision"], watch)
            reset = self.request(path=parent)[1]
            self.assertEqual(reset["revision"], initial["revision"])
            self.assertEqual(reset["budgets"], initial["budgets"])
            self.assertEqual(reset["serverTime"], int(clock.return_value * 1000))
            reserve(0)
            self.assertEqual(self.request("PUT", ROSTER, data=UPDATE)[0], 204)
            self.assertEqual(self.request(path=child, auth=devices[0])[0], 404)
            self.assertEqual(self.request(path=parent)[1]["budgets"], {})

    def punishment_family(self):
        keys = ["11" * 32, "22" * 32, "33" * 32]
        grants = {hashlib.sha256(bytes.fromhex(key)).hexdigest(): {
            "group": child, "grant": "sealed",
            "time": {"id": child, "school": [20]*7, "holiday": [20]*7, "mode": "school"}}
            for key, child in zip(keys, [FIRST, FIRST, SECOND])}
        self.assertEqual(self.request("PUT", data={**CREATE, "appSync": grants})[0], 201)
        return ["FamillyApps " + key for key in keys]

    def test_live_clock_wakes_at_punishment_end_without_a_write(self):
        registry = self.server.boxes.families
        now = families.datetime(2027, 1, 4, 12, tzinfo=families.ZONE).timestamp()
        with patch.object(self.server.boxes, "clock", return_value=now) as clock, \
                patch.object(registry, "clock", clock):
            phone, _, _ = self.punishment_family()
            self.assertEqual(self.request("PUT", FAMILY + "/punishment",
                data={"child": FIRST, "version": 1, "minutes": 1})[0], 204)
            path = FAMILY + "/time-live"
            session = self.request(path=path)[1]["budgets"][FIRST]["punishment"]["id"]
            self.assertEqual(self.request("PUT", families.TIME_ROUTE, phone,
                {"answer": {"session": session, "index": 0, "correct": False}})[0], 200)
            before = self.request(path=path)[1]
            clock.return_value += 119.5
            self.assertEqual(self.request(path=path)[1]["revision"], before["revision"])

            def wait(delay):
                self.assertLessEqual(delay, 1)
                clock.return_value += delay

            with patch.object(registry.time_changed, "wait", side_effect=wait):
                after = self.request(path=path + "/" + before["revision"])[1]
            self.assertNotEqual(before["revision"], after["revision"])
            self.assertNotIn("punishment", after["budgets"][FIRST])

    def test_punishment_is_per_child_and_only_a_parent_can_start_or_cancel(self):
        phone, tablet, sibling = self.punishment_family()
        route = FAMILY + "/punishment"
        start = {"child": FIRST, "version": 1, "minutes": 300}
        reserve = {"active": True, "lease": "", "unused": 0}
        self.assertEqual(self.request("PUT", route, APPLICANT, start)[0], 403)
        self.assertEqual(self.request("PUT", route, phone, start)[0], 401)
        for invalid in [True, 0, -1, 1441, 2.5, "5"]:
            self.assertEqual(self.request("PUT", route, data=dict(start, minutes=invalid))[0], 400)
        self.assertEqual(self.request("PUT", route, data=dict(start, version=2))[0], 409)
        self.assertEqual(self.request("PUT", route, data=dict(start, child="f"*32))[0], 409)
        self.assertEqual(self.request("PUT", route, data=start)[0], 204)
        self.assertEqual(self.request("PUT", route, data=start)[0], 409)
        session = self.request()[1]["budgets"][FIRST]["punishment"]
        self.assertEqual(session["total"], 300)
        self.assertEqual(self.request(path=FAMILY+"/time-live")[1]["budgets"][FIRST]["punishment"], session)
        for auth in (phone, tablet):
            receipt = self.request("PUT", families.TIME_ROUTE, auth, reserve)[1]
            self.assertEqual(receipt["credit"], 0)
            self.assertEqual(receipt["punishment"], session)
        self.assertNotIn("punishment", self.request("PUT", families.TIME_ROUTE, sibling, reserve)[1])
        answer = {"answer": {"session": session["id"], "index": 0, "correct": True}}
        self.assertEqual(self.request("PUT", families.TIME_ROUTE, sibling, answer)[0], 409)
        for invalid in [{"index": False}, {"correct": 1}, {"child": FIRST}]:
            self.assertEqual(self.request("PUT", families.TIME_ROUTE, phone,
                {"answer": {**answer["answer"], **invalid}})[0], 400)
        with ThreadPoolExecutor(2) as pool:
            results = pool.map(lambda auth: self.request("PUT", families.TIME_ROUTE, auth, answer)[0],
                               (phone, tablet))
            self.assertEqual(sorted(results), [200, 409])
        self.stop()
        self.start()
        current = self.request()[1]["budgets"][FIRST]
        self.assertEqual(current["charged"], 0)
        self.assertEqual(current["punishment"]["answered"], 1)
        self.assertEqual(current["punishment"]["deadline"], session["deadline"] - 60000)
        self.assertEqual(self.request("PUT", FAMILY + "/time-reset", data={
            "child": FIRST, "version": 1, "renewAt": current["renewAt"]})[0], 204)
        self.assertEqual(self.request()[1]["budgets"][FIRST]["punishment"], current["punishment"])
        cancel = {"child": FIRST, "version": 1, "session": session["id"]}
        self.assertEqual(self.request("PUT", route, data=cancel)[0], 204)
        self.assertEqual(self.request("PUT", families.TIME_ROUTE, phone, reserve)[1]["credit"], 30000)
        self.assertEqual(self.request("PUT", route, data=start)[0], 204)
        self.assertEqual(self.request("PUT", route, data=cancel)[0], 409)
        self.assertEqual(self.request("PUT", families.TIME_ROUTE, phone, answer)[0], 409)

    def test_punishment_quarters_zero_floor_and_final_wait(self):
        now = families.datetime(2027, 1, 4, 23, 55, tzinfo=families.ZONE).timestamp()
        with patch.object(self.server.boxes, "clock", return_value=now) as clock, \
                patch.object(self.server.boxes.families, "clock", clock):
            phone, tablet, _ = self.punishment_family()
            start = {"child": FIRST, "version": 1, "minutes": 15}
            self.assertEqual(self.request("PUT", FAMILY + "/punishment", data=start)[0], 204)

            def read():
                return self.request()[1]["budgets"][FIRST].get("punishment")

            def submit(index, correct):
                result, reply = self.request("PUT", families.TIME_ROUTE, phone if index % 2 else tablet,
                    {"answer": {"session": session, "index": index, "correct": correct}})
                self.assertEqual(result, 200)
                return reply.get("punishment")

            session = read()["id"]
            self.assertEqual(read()["total"], 15)
            for i in range(14):
                submit(i, True)
            clock.return_value = now + 899.999
            self.assertEqual(read()["total"], 15)
            clock.return_value = now + 900
            self.assertEqual(submit(14, True)["total"], 25)
            self.assertEqual(read()["deadline"], int(clock.return_value * 1000))
            clock.return_value = now + 2700
            self.assertEqual(read()["total"], 45)
            self.assertEqual(submit(15, False)["deadline"], int((clock.return_value + 60) * 1000))
            for i in range(16, 45):
                submit(i, False)
            self.assertEqual(read()["correct"], 15)
            self.assertIsNone(self.request("PUT", families.TIME_ROUTE, phone, {
                "answer": {"session": session, "index": 45, "correct": True}})[1])
            clock.return_value += 1799.999
            self.assertEqual(read()["total"], 45)
            clock.return_value += 0.001
            self.assertIsNone(read())
            self.assertEqual(self.request("PUT", FAMILY + "/punishment", data=dict(start, minutes=1))[0], 204)
            session = read()["id"]
            self.assertIsNone(submit(0, True))
            self.assertIsNone(read())

    def test_calendar_and_schedule_validation(self):
        plan = {"id": FIRST, "school": list(range(7)), "holiday": list(range(10,17)),
                "mode": "dates", "from": "2026-03-29", "until": "2026-03-29"}
        self.assertTrue(families._valid_schedule(plan))
        for bad in [{"school": [1]*6}, {"holiday": [True]*7}, {"school":[1441]*7},
                    {"from":"2026-03-31"}, {"mode": "other"}]:
            self.assertFalse(families._valid_schedule({**plan, **bad}))
        start = families.datetime(2026, 3, 29, tzinfo=families.ZONE).timestamp()
        day, limit, renewal = families._today(plan, start)
        self.assertEqual((day, limit), ("2026-03-29", 16))
        self.assertEqual(renewal / 1000 - start, 23 * 3600)
        self.assertEqual(families._today(plan, renewal / 1000)[1], 0)
