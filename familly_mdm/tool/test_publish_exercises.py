"""Vérifie la publication du catalogue MDM sans réseau, signature ni SDK."""

import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import publish_exercises as exercises
from verify_release import verify_exercises


class ExercisePublicationTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.catalog = self.root / "exercises/v1/catalog.json"
        self.manifest = self.catalog.with_name("manifest.json")
        self.source = self.root / "source.json"
        self.data = json.loads(exercises.SOURCE.read_bytes())

    def test_publishes_exact_bytes_and_manifest_for_current_asset(self):
        exercises.publish(self.root, expanded=False)
        raw = exercises.SOURCE.read_bytes()
        self.assertEqual(self.catalog.read_bytes(), raw)
        self.assertEqual(json.loads(self.manifest.read_bytes()), {
            "schema": 1, "version": self.data["version"],
            "sizeBytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest(),
        })
        self.assertEqual(verify_exercises(self.root, expanded=False), self.data["version"])

    def test_update_without_rebuilding_apk_and_refusal_over_one_mib(self):
        self.data["version"] = 2**31 + 1
        raw = json.dumps(self.data).encode().ljust(1024**2)
        self.source.write_bytes(raw)
        exercises.publish(self.root, self.source, expanded=False)
        self.assertEqual(verify_exercises(self.root, expanded=False), self.data["version"])
        self.source.write_bytes(raw + b" ")
        with self.assertRaisesRegex(ValueError, "1 Mio"):
            exercises.publish(self.root, self.source, expanded=False)
        self.assertEqual(self.catalog.read_bytes(), raw)
        self.assertEqual(verify_exercises(self.root, expanded=False), self.data["version"])

    def test_existing_site_refuses_reused_and_older_versions(self):
        self.data["version"] = 2
        self.source.write_bytes(json.dumps(self.data).encode())
        exercises.publish(self.root, self.source, expanded=False)
        exercises.publish(self.root, self.source, expanded=False)
        for version in (1, 2):
            self.data["version"] = version
            self.source.write_bytes(json.dumps(self.data).encode() + b"\n")
            with self.assertRaisesRegex(ValueError, "Augmentez la version"):
                exercises.publish(self.root, self.source, expanded=False)
            self.assertEqual(verify_exercises(self.root, expanded=False), 2)
        self.data["version"] = 3
        self.source.write_bytes(json.dumps(self.data).encode())
        exercises.publish(self.root, self.source, expanded=False)
        self.assertEqual(verify_exercises(self.root, expanded=False), 3)

    def test_invalid_source_metadata(self):
        for field, value in (("schema", True), ("schema", 2), ("version", 0), ("version", "1"),
                             ("version", 2**63), ("version", 1.0), ("subjects", {}), ("extra", None)):
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                exercises.catalog_manifest(json.dumps({**self.data, field: value}).encode())

    def test_rejects_bad_cards_and_templates(self):
        levels = self.data["subjects"]["maths"]
        cards = [{"question": str(i), "answer": str(i)} for i in range(4)]
        valid = {"type": "add", "a": [2, 9], "b": [10, 10]}
        levels["CE2"] = {"templates": [valid], "cards": cards}
        exercises.catalog_manifest(json.dumps(self.data).encode())
        for group in ({}, {"cards": cards[:3]}, {"cards": cards + [{"question": "A", "answer": "０"}]},
                      {"templates": [valid, valid]}, {"templates": [{**valid, "a": [3, 2]}]},
                      {"templates": [{**valid, "type": "voltage"}]}, {"templates": [False]}):
            with self.subTest(group=group), self.assertRaises(ValueError):
                levels["CE2"] = group
                exercises.catalog_manifest(json.dumps(self.data).encode())

    def test_verifier_rejects_stale_or_invalid_manifest(self):
        exercises.publish(self.root, expanded=False)
        data = json.loads(self.manifest.read_bytes())
        for key, value in (("version", data["version"] + 1), ("schema", True), ("downloadUrl", "/somewhere"),
                           ("sha256", "0" * 64), ("sizeBytes", 1024**2 + 1), ("version", True)):
            self.manifest.write_text(json.dumps({**data, key: value}))
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                verify_exercises(self.root, expanded=False)
        self.manifest.write_bytes(b'{"schema":1,"schema":1}')
        with self.assertRaisesRegex(ValueError, "dupliquée"):
            verify_exercises(self.root, expanded=False)

    @patch("verify_release.http.client.HTTPSConnection")
    def test_uses_fixed_https_routes_and_refuses_redirects(self, connect):
        exercises.publish(self.root, expanded=False)
        response = connect.return_value.getresponse.return_value.__enter__.return_value
        response.status = 200
        response.read.side_effect = [self.manifest.read_bytes(), self.catalog.read_bytes()]
        self.assertEqual(verify_exercises(None, expanded=False), self.data["version"])
        paths = [call.args[1] for call in connect.return_value.request.call_args_list]
        self.assertEqual(paths, ["/exercises/v1/manifest.json", "/exercises/v1/catalog.json"])
        response.status = 302
        with self.assertRaisesRegex(ValueError, "HTTP 302"):
            verify_exercises(None, expanded=False)


if __name__ == "__main__":
    unittest.main()
