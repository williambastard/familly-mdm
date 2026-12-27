"""Vérifie le contrat de téléchargement sans réseau ni SDK Android."""

import hashlib
import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import publish_exercises as exercises
import verify_release as release
from parent_downloads import render_page
from publish_apk import PARENT_PERMISSIONS, TEMPLATE


class ReleaseTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.site = Path(tmp.name)
        exercises.publish(cls.site)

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
        parent_content = b"apk parent!"
        parent_digest = hashlib.sha256(parent_content).hexdigest()
        self.parent_filename = f"familly-parent-42-{parent_digest[:12]}.apk"
        self.parent = {
            **self.data, "packageName": release.PARENT_PACKAGE, "sizeBytes": len(parent_content),
            "sha256": parent_digest, "downloadUrl": f"https://{release.HOST}/{self.parent_filename}",
        }
        for name in (self.parent_filename, "familly-parent.apk"):
            (self.folder / name).write_bytes(parent_content)
        (self.folder / "version-parent.json").write_text(json.dumps(self.parent))
        (self.folder / "index.html").write_text(render_page(TEMPLATE, self.data, self.parent))
        (self.folder / "provision.png").write_bytes(b"\x89PNG\r\n\x1a\n")
        shutil.copytree(self.site / "exercises", self.folder / "exercises")
        env = patch.dict(os.environ, {"ANDROID_HOME": str(self.folder)})
        env.start()
        self.addCleanup(env.stop)

    def verify(self, **changes):
        (self.folder / "version.json").write_text(json.dumps({**self.data, **changes}))
        release.verify(self.folder)

    @patch("publish_apk.subprocess.check_output")
    def test_only_the_mdm_certificate_can_sign_the_apk(self, command):
        apk = self.folder / self.filename
        self.assertRegex(release.CERTIFICATE, r"^[a-f0-9]{64}$")
        signer = f"Signer #1 certificate SHA-256 digest: {release.CERTIFICATE}\n"
        manifest = f"package: name='{release.PACKAGE}' versionCode='42' versionName='0.1.0'"
        command.side_effect = [signer, manifest]
        self.assertEqual(release.verify_apk(apk, 42, self.folder), "0.1.0")

        other = "Signer #1 certificate SHA-256 digest: " + "0" * 64 + "\n"
        for output in ("", other, signer + other.replace("#1", "#2")):
            with self.subTest(output=output), self.assertRaisesRegex(ValueError, "Certificat"):
                command.side_effect = [output]
                release.verify_apk(apk, 42, self.folder)

    @patch("publish_apk.subprocess.check_output")
    def test_parent_rejects_sensitive_permissions_and_services(self, command):
        signer = f"Signer #1 certificate SHA-256 digest: {release.CERTIFICATE}\n"
        package = release.PARENT_PACKAGE
        badging = f"package: name='{package}' versionCode='42' versionName='0.1.0'\n"
        badging += "".join(f"uses-permission: name='android.permission.{p}'\n" for p in PARENT_PERMISSIONS)
        apk = self.folder / self.parent_filename
        command.side_effect = [signer, badging, '"android.permission.BIND_JOB_SERVICE"']
        self.assertEqual(release.verify_apk(apk, 42, self.folder, package), "0.1.0")
        for permission in ("BIND_ACCESSIBILITY_SERVICE", "BIND_DEVICE_ADMIN",
                           "BIND_NOTIFICATION_LISTENER_SERVICE", "REQUEST_INSTALL_PACKAGES", "READ_SMS"):
            with self.subTest(permission=permission), self.assertRaisesRegex(ValueError, "Autorisations"):
                command.side_effect = [signer, badging, f'"android.permission.{permission}"']
                release.verify_apk(apk, 42, self.folder, package)

    @patch("verify_release.verify_apk", return_value="0.1.0")
    def test_checks_android_version(self, verify):
        with patch("builtins.print"):
            self.verify()
        self.assertEqual(verify.call_args.args[1], 42)
        self.assertEqual([call.args[3] for call in verify.call_args_list],
                         [release.PACKAGE, release.PARENT_PACKAGE])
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

    @patch("verify_release.verify_apk", return_value="0.1.0")
    def test_parent_link_must_serve_the_parent_build(self, _verify):
        (self.folder / "familly-parent.apk").write_bytes((self.folder / self.filename).read_bytes())
        with self.assertRaisesRegex(ValueError, "empreinte"):
            self.verify()

    def test_requires_an_iphone_download(self):
        page = self.folder / "index.html"
        page.write_text(page.read_text().replace(release.IOS_PROJECT, "#"))
        with self.assertRaisesRegex(ValueError, "iPhone"):
            self.verify()

    def test_release_requires_matching_exercise_catalog(self):
        catalog = self.folder / "exercises/v1/catalog.json"
        catalog.write_bytes(catalog.read_bytes() + b" ")
        with self.assertRaisesRegex(ValueError, "catalogue"):
            self.verify()

    def test_release_refuses_an_incomplete_archive(self):
        packed = self.folder / "exercises/v2/catalog.zip"
        packed.write_bytes(packed.read_bytes()[:-25])
        with self.assertRaisesRegex(ValueError, "catalogue"):
            self.verify()

    def test_release_refuses_an_incomplete_guided_archive(self):
        packed = self.folder / "exercises/v3/catalog.zip"
        packed.write_bytes(packed.read_bytes()[:-25])
        with self.assertRaisesRegex(ValueError, "catalogue"):
            self.verify()

    @patch("verify_release.http.client.HTTPSConnection")
    def test_rejects_access_login_redirect(self, connect):
        connect.return_value.getresponse.return_value.__enter__.return_value.status = 302
        with self.assertRaisesRegex(ValueError, "HTTP 302"):
            release.verify(None)
        connect.return_value.request.assert_called_once()


if __name__ == "__main__":
    unittest.main()
