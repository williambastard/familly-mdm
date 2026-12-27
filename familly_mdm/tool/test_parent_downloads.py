"""Contrôle les deux parcours parent sans Xcode, clé de signature ni serveur."""

import json
import plistlib
import tempfile
import unittest
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from zipfile import ZipFile

from parent_downloads import IOS_PROJECT, IPA_NAME, prepare_site
from publish_apk import TEMPLATE


class ParentDownloadsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.ipa = Path(tmp.name) / IPA_NAME
        self.site = Path(tmp.name) / "site"
        self.site.mkdir()
        (self.site / "version.json").write_text(json.dumps({
            "versionName": "1.2.3", "versionCode": 123, "sha256": "a" * 64, "sizeBytes": 1048576,
        }))
        (self.site / "version-parent.json").write_text(json.dumps({
            "versionName": "1.2.3", "versionCode": 123, "sha256": "b" * 64, "sizeBytes": 2097152,
        }))
        self.password_hash = "$2a$14$" + "A" * 53

    def export(self, *, bundle="org.familly.mdm.parent", profile=True):
        info = {
            "CFBundleIdentifier": bundle, "CFBundleShortVersionString": "0.9.4",
            "CFBundleSupportedPlatforms": ["iPhoneOS"], "CFBundleExecutable": "Runner",
        }
        with ZipFile(self.ipa, "w") as archive:
            folder = "Payload/Familly Parent.app/"
            archive.writestr(folder + "Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            archive.writestr(folder + "Runner", b"test")
            archive.writestr(folder + "_CodeSignature/CodeResources", b"test")
            if profile:
                archive.writestr(folder + "embedded.mobileprovision", b"test")

    def check_page(self, *, private, password_hash=""):
        with redirect_stderr(StringIO()):
            route = prepare_site(self.site, TEMPLATE, self.ipa, password_hash)
        page = (self.site / "index.html").read_text()
        self.assertIn('href="/familly-mdm.apk" download', page)
        self.assertIn('href="/familly-parent.apk" download', page)
        self.assertIn("APK Parent · 2,0 Mio", page)
        self.assertIn("b" * 64, page)
        self.assertIn('href="/provision.png"', page)
        self.assertIn("Familly MDM · iOS", page)
        self.assertIn("Le mode Enfant permet de demander une application de l’App Store", page)
        self.assertIn("1.2.3 (123)", page)
        self.assertNotIn("{{", page)
        self.assertNotIn(self.password_hash, page)
        self.assertFalse((self.site / IPA_NAME).exists())
        if private:
            self.assertEqual(route, "private_ipa")
            self.assertIn('href="/familly-parent.ipa"', page)
            self.assertIn("v0.9.4", page)
            self.assertNotIn(IOS_PROJECT, page)
        else:
            self.assertEqual(route, "no_ipa")
            self.assertNotIn(IPA_NAME, page)
            self.assertIn(f'href="{IOS_PROJECT}"', page)

    def test_requires_separate_password_and_ipa(self):
        self.check_page(private=False)
        self.check_page(private=False, password_hash=self.password_hash)
        self.export()
        self.check_page(private=False)
        self.check_page(private=False, password_hash="plain-text")
        self.check_page(private=True, password_hash=self.password_hash)
        self.ipa.unlink()
        self.check_page(private=False, password_hash=self.password_hash)

    def test_bad_exports_keep_android_and_source_downloads_available(self):
        self.ipa.write_bytes(b"not an ipa")
        self.check_page(private=False, password_hash=self.password_hash)
        with ZipFile(self.ipa, "w") as archive:
            archive.writestr("Payload/Runner.app/Info.plist", b"<plist><dict>")
        self.check_page(private=False, password_hash=self.password_hash)
        self.export(bundle="org.example.other")
        self.check_page(private=False, password_hash=self.password_hash)
        self.export(profile=False)
        self.check_page(private=False, password_hash=self.password_hash)


if __name__ == "__main__":
    unittest.main()
