#!/usr/bin/env python3
"""Vérifie la publication de Familly MDM en HTTPS ou dans un dossier local."""

import argparse
import hashlib
import http.client
import json
import os
import re
import subprocess
import tempfile
from contextlib import contextmanager
from pathlib import Path
from typing import Optional

import publish_exercises as exercises
import exercise_bank as bank
from parent_downloads import IPA_NAME, IOS_PROJECT
from publish_apk import CERTIFICATE, PACKAGE, verify_apk

HOST = "mdm.corevault.fr"


@contextmanager
def resource(folder: Optional[Path], filename: str):
    if folder is not None:
        with (folder / (filename or "index.html")).open("rb") as stream:
            yield stream
        return
    connection = http.client.HTTPSConnection(HOST, timeout=30)
    try:
        connection.request("GET", "/" + filename, headers={"Accept-Encoding": "identity"})
        with connection.getresponse() as response:
            if response.status != 200:
                raise ValueError(f"/{filename} a renvoyé HTTP {response.status}.")
            yield response
    finally:
        connection.close()


def _read_catalog(folder, route, schema, filename, limit):
    with resource(folder, f"{route}/manifest.json") as stream:
        raw = stream.read(16385)
    if len(raw) > 16384:
        raise ValueError("Le manifeste des exercices dépasse 16 Kio.")
    manifest = exercises.decode(raw)
    if (manifest.keys() != {"schema", "version", "sizeBytes", "sha256"} or
            any(type(manifest[key]) is not int for key in ("schema", "version", "sizeBytes")) or
            manifest["schema"] != schema or not 1 <= manifest["version"] < 2**63 or
            not 0 < manifest["sizeBytes"] <= limit or
            not isinstance(manifest["sha256"], str) or not re.fullmatch(r"[a-f0-9]{64}", manifest["sha256"])):
        raise ValueError("Manifeste des exercices invalide.")
    with resource(folder, f"{route}/{filename}") as stream:
        catalog = stream.read(manifest["sizeBytes"] + 1)
    if len(catalog) != manifest["sizeBytes"] or hashlib.sha256(catalog).hexdigest() != manifest["sha256"]:
        raise ValueError("Version, taille ou empreinte du catalogue d’exercices incorrecte.")
    return manifest, catalog


def verify_exercises(folder: Optional[Path], *, expanded=True) -> int:
    manifest, catalog = _read_catalog(folder, exercises.ROUTE, 1, "catalog.json", exercises.MAX_BYTES)
    if exercises.catalog_manifest(catalog) != manifest:
        raise ValueError("Version du catalogue d’exercices incorrecte.")
    if expanded:
        metadata, packed = _read_catalog(folder, bank.ROUTE, 2, "catalog.zip", bank.MAX_BYTES)
        if metadata["version"] != manifest["version"]:
            raise ValueError("Les deux formats du catalogue doivent annoncer la même édition.")
        bank.validate(packed, catalog)
    return manifest["version"]


def verify(folder: Optional[Path]) -> None:
    tools = Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0"
    with resource(folder, "version.json") as stream:
        raw = stream.read(16385)
    if len(raw) > 16384:
        raise ValueError("version.json dépasse 16 Kio.")
    data = json.loads(raw.decode("utf-8"))
    if not isinstance(data, dict) or data.get("packageName") != PACKAGE or data.get("certificateSha256") != CERTIFICATE:
        raise ValueError("Paquet ou certificat inattendu dans version.json.")
    code, name = data.get("versionCode"), data.get("versionName")
    size, digest = data.get("sizeBytes"), data.get("sha256")
    if (type(code) is not int or not 1 < code <= 2_100_000_000 or
            not isinstance(name, str) or not name.strip() or
            type(size) is not int or not 0 < size <= 200 * 1024**2 or
            not isinstance(digest, str) or not re.fullmatch(r"[a-f0-9]{64}", digest)):
        raise ValueError("Version, taille ou empreinte incorrecte dans version.json.")
    filename = f"familly-mdm-{code}-{digest[:12]}.apk"
    if data.get("downloadUrl") != f"https://{HOST}/{filename}":
        raise ValueError("URL de l’APK versionné incorrecte.")

    with resource(folder, "") as stream:
        page = stream.read(1024**2)
    if not all(item in page for item in (b'href="/familly-mdm.apk"', b"/provision.png", digest.encode(), str(code).encode())):
        raise ValueError("Page de téléchargement absente ou obsolète.")
    private = f'href="/{IPA_NAME}"'.encode() in page
    sources = f'href="{IOS_PROJECT}"'.encode() in page
    if private == sources or b"{{IOS_" in page:
        raise ValueError("Lien de téléchargement iPhone absent ou ambigu.")
    if folder is None:
        connection = http.client.HTTPSConnection(HOST, timeout=30)
        try:
            connection.request("HEAD", "/" + IPA_NAME)
            with connection.getresponse() as response:
                if response.status != (401 if private else 404):
                    raise ValueError("Protection de l’IPA iPhone incorrecte.")
        finally:
            connection.close()
    with resource(folder, "provision.png") as stream:
        if stream.read(8) != b"\x89PNG\r\n\x1a\n":
            raise ValueError("Image PNG d’inscription absente ou invalide.")
    catalog_version = verify_exercises(folder, expanded=True)

    with tempfile.TemporaryDirectory() as tmp:
        apk = Path(tmp) / filename
        for route in ("familly-mdm.apk", filename):
            sha = hashlib.sha256()
            with resource(folder, route) as stream, apk.open("wb") as target:
                for chunk in iter(lambda: stream.read(1024**2), b""):
                    if target.tell() + len(chunk) > size:
                        raise ValueError(f"{route} dépasse la taille annoncée.")
                    target.write(chunk)
                    sha.update(chunk)
            if apk.stat().st_size != size or sha.hexdigest() != digest:
                raise ValueError(f"Taille ou empreinte incorrecte pour {route}.")
        if verify_apk(apk, code, tools) != name:
            raise ValueError("Nom de version différent de celui de l’APK.")
    print(f"Publication vérifiée — {PACKAGE} {name} ({code}) · SHA-256 {digest} · Exercices v{catalog_version}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dossier", type=Path, nargs="?", help=f"Sans dossier, contrôle https://{HOST}/")
    parser.add_argument("--exercises-only", action="store_true", help="Contrôler uniquement les exercices, sans SDK")
    args = parser.parse_args()
    if not args.exercises_only and not os.environ.get("ANDROID_HOME"):
        parser.error("Définissez ANDROID_HOME pour accéder au SDK Android.")
    try:
        if args.exercises_only:
            print(f"Catalogue d’exercices vérifié · v{verify_exercises(args.dossier, expanded=True)}"
                  f" · {len(bank.SUBJECTS) * bank.ROWS} exercices par niveau")
        else:
            verify(args.dossier)
    except (ValueError, OSError, RecursionError, http.client.HTTPException, subprocess.CalledProcessError) as error:
        parser.error(str(error))
