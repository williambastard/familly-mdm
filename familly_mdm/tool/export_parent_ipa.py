#!/usr/bin/env python3
"""Exporte sur Mac l’archive signée par Xcode et prépare l’IPA privée du site."""

import argparse
import plistlib
import subprocess
import tempfile
from datetime import datetime, timezone
from pathlib import Path

from parent_downloads import IPA_NAME, ios_version


def export(archive: Path, folder: Path) -> None:
    app = plistlib.loads((archive / "Info.plist").read_bytes())["ApplicationProperties"]
    if app["CFBundleIdentifier"] != "org.familly.mdm.parent":
        raise ValueError("L’archive doit contenir Familly Parent.")
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        work = Path(tmp)
        # Utiliser le profil disponible sans demander à Xcode d’enregistrer le Mac.
        options = work / "ExportOptions.plist"
        options.write_bytes(plistlib.dumps({
            "method": "debugging", "destination": "export", "teamID": app["Team"],
            "signingStyle": "automatic", "thinning": "<none>", "manageAppVersionAndBuildNumber": False,
        }))
        subprocess.run(["xcodebuild", "-exportArchive", "-archivePath", archive,
                        "-exportOptionsPlist", options, "-exportPath", work / "export"], check=True)
        ipa, = (work / "export").glob("*.ipa")
        version = ios_version(ipa)
        subprocess.run(["ditto", "-x", "-k", ipa, work / "unpacked"], check=True)
        bundle, = (work / "unpacked/Payload").glob("*.app")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
        profile = plistlib.loads(subprocess.check_output([
            "security", "cms", "-D", "-i", bundle / "embedded.mobileprovision",
        ]))
        expires = profile["ExpirationDate"].replace(tzinfo=timezone.utc)
        if (not profile.get("ProvisionedDevices") or expires <= datetime.now(timezone.utc)
                or profile["Entitlements"]["application-identifier"] != app["Team"] + "." + app["CFBundleIdentifier"]):
            raise ValueError("Profil Apple expiré, incompatible ou sans appareil enregistré.")
        # Ne remplacer la dernière version qu’après validation de l’export.
        ipa.replace(folder / IPA_NAME)
        print(f"Familly Parent {version} · profil valable jusqu’au {expires.date()} · {folder / IPA_NAME}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", nargs="?", type=Path, default=Path("build/ios/archive/Runner.xcarchive"))
    parser.add_argument("--output", type=Path, default=Path("build/ios/parent"))
    args = parser.parse_args()
    export(args.archive.resolve(), args.output.resolve())
