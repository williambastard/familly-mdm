"""Vérifie le contrat de téléchargement sans réseau ni SDK Android."""

import hashlib
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import verify_release as release


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        content = b"apk de test"
        digest = hashlib.sha256(content).hexdigest()
        self.filename = f"familly-mdm-42-{digest[:12]}.apk"
        self.data = {
            "packageName": release.PACKAGE, "certificateSha256": release.CERTIFICATE,
            "versionCode": 42, "versionName": "0.1.0", "sha256": digest,
            "sizeBytes": len(content), "downloadUrl": f"https://{release.HOST}/{self.filename}",
        }
        for name in (self.filename, "familly-mdm.apk"):
            (self.folder / name).write_bytes(content)
        (self.folder / "index.html").write_text(f"/familly-mdm.apk /provision.png {digest} 42")
        (self.folder / "provision.png").write_bytes(b"\x89PNG\r\n\x1a\n")
        env = patch.dict(os.environ, {"ANDROID_HOME": str(self.folder)})
        env.start()
        self.addCleanup(env.stop)

    def verify(self, **changes):
        (self.folder / "version.json").write_text(json.dumps({**self.data, **changes}))
        release.verify(self.folder)

    @patch("verify_release.verify_apk", return_value="0.1.0")
    def test_checks_android_version(self, verify):
        with patch("builtins.print"):
            self.verify()
        self.assertEqual(verify.call_args.args[1], 42)
        with self.assertRaisesRegex(ValueError, "Nom de version"):
            self.verify(versionName="0.2.0")

    def test_rejects_bad_metadata(self):
        for key, value in (("downloadUrl", "https://example.org/" + self.filename),
                           ("packageName", "org.example"), ("versionCode", "42"),
                           ("sizeBytes", True), ("certificateSha256", "0" * 64)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.verify(**{key: value})

    def test_both_downloads_must_match(self):
        for name in (self.filename, "familly-mdm.apk"):
            path = self.folder / name
            content = path.read_bytes()
            path.write_bytes(content[:-1] + b"!")
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "empreinte"):
                self.verify()
            path.write_bytes(content)

    @patch("verify_release.http.client.HTTPSConnection")
    def test_rejects_access_login_redirect(self, connect):
        connect.return_value.getresponse.return_value.__enter__.return_value.status = 302
        with self.assertRaisesRegex(ValueError, "HTTP 302"):
            release.verify(None)
        connect.return_value.request.assert_called_once()


if __name__ == "__main__":
    unittest.main()
