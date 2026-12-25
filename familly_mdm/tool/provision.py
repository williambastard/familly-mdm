#!/usr/bin/env python3
"""Génère localement le contenu du QR d’enrôlement Android de Familly MDM."""

import argparse
import base64
import hashlib
import json
from pathlib import Path
from urllib.parse import urlsplit
from zipfile import BadZipFile, ZipFile


def payload(apk: Path, url: str) -> dict:
    parsed = urlsplit(url)
    if (
        parsed.scheme != "https"
        or not parsed.hostname
        or parsed.username is not None
        or parsed.fragment
        or any(ch.isspace() for ch in url)
    ):
        raise ValueError("Indiquez une URL HTTPS directe, sans identifiants ni fragment.")
    with ZipFile(apk) as archive:
        if "AndroidManifest.xml" not in archive.namelist():
            raise ValueError("L’archive ne contient pas de manifeste APK.")

    checksum = hashlib.sha256()
    with apk.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    digest = base64.urlsafe_b64encode(checksum.digest()).decode("ascii").rstrip("=")
    return {
        "android.app.extra.PROVISIONING_DEVICE_ADMIN_COMPONENT_NAME": "org.familly.mdm/.FamilyAdminReceiver",
        "android.app.extra.PROVISIONING_DEVICE_ADMIN_PACKAGE_DOWNLOAD_LOCATION": url,
        "android.app.extra.PROVISIONING_DEVICE_ADMIN_PACKAGE_CHECKSUM": digest,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path, help="Fichier APK signé")
    parser.add_argument("url", help="URL HTTPS de ce même fichier")
    args = parser.parse_args()
    try:
        print(json.dumps(payload(args.apk, args.url), separators=(",", ":")))
    except (OSError, ValueError, BadZipFile) as exc:
        parser.error(str(exc))
