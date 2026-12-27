"""Signe la compilation Android isolée et ne publie que les fichiers vérifiés."""

import argparse
import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import NamedTuple

from parent_downloads import render_page
from provision import payload

PACKAGE = "org.familly.mdm"
PARENT_PACKAGE = "org.familly.mdm.parent"
PARENT_PERMISSIONS = {
    "INTERNET", "ACCESS_NETWORK_STATE", "CAMERA", "USE_BIOMETRIC",
    "POST_NOTIFICATIONS", "RECEIVE_BOOT_COMPLETED",
}
# Identité publique de la première diffusion. Une autre clé casserait les mises à jour.
ROOT = Path(__file__).resolve().parents[1]
CERTIFICATE = (ROOT / "android/mdm-certificate.sha256").read_text(encoding="ascii").strip()
TEMPLATE = ROOT / "deploy/apk/index.html"


class SignedApk(NamedTuple):
    path: Path
    filename: str
    metadata: dict


def verify_apk(apk: Path, version: int, tools: Path, package: str = PACKAGE) -> str:
    """Vérifie la signature et le manifeste Android, puis renvoie le nom de version."""
    certs = subprocess.check_output(
        [tools / "apksigner", "-J-enable-native-access=ALL-UNNAMED", "verify", "--print-certs", apk],
        text=True,
    )
    if re.findall(r"certificate SHA-256 digest: ([a-f0-9]+)", certs) != [CERTIFICATE]:
        raise ValueError("Certificat de diffusion inattendu.")
    badging = subprocess.check_output([tools / "aapt2", "dump", "badging", apk], text=True)
    info = re.search(r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", badging, re.M)
    if (not info or info[1] != package or int(info[2]) != version or
            "application-debuggable" in badging or not 1 < version <= 2_100_000_000):
        raise ValueError("Paquet, version ou mode de compilation incorrect.")
    if package == PARENT_PACKAGE:
        # Component permissions (notably AccessibilityService) aren't in uses-permission.
        manifest = subprocess.check_output(
            [tools / "aapt2", "dump", "xmltree", "--file", "AndroidManifest.xml", apk], text=True,
        )
        requested = set(re.findall(r"uses-permission[^:]*: name='android\.permission\.(\w+)'", badging))
        permissions = set(re.findall(r'"android\.permission\.(\w+)"', manifest))
        if (requested != PARENT_PERMISSIONS or
                permissions - PARENT_PERMISSIONS - {"BIND_JOB_SERVICE", "DUMP"} or
                "android.accessibilityservice.AccessibilityService" in manifest):
            raise ValueError("Autorisations inattendues dans Familly Parent.")
    return info[3]


def publish(unsigned: Path, parent_unsigned: Path, version: int, secrets: Path, output: Path) -> None:
    import qrcode

    origin = os.environ["FAMILLY_UPDATE_ORIGIN"]
    if not re.fullmatch(r"https://[a-zA-Z0-9.-]+", origin):
        raise ValueError("Origine HTTPS sans chemin requise.")
    tools = Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0"
    signer = [tools / "apksigner", "-J-enable-native-access=ALL-UNNAMED"]
    if output.exists():
        raise FileExistsError("Le dossier de publication doit être nouveau.")
    with tempfile.TemporaryDirectory() as tmp:
        key = Path(tmp) / "key.p12"
        encoded = (secrets / "FAMILLY_KEYSTORE_B64").read_bytes()
        key.write_bytes(base64.b64decode(b"".join(encoded.split()), validate=True))
        password = "file:" + str(secrets / "FAMILLY_STORE_PASSWORD")

        def sign(source: Path, package: str, prefix: str) -> SignedApk:
            apk = Path(tmp) / f"{prefix}.apk"
            subprocess.run([tools / "zipalign", "-c", "-P", "16", "4", source], check=True)
            subprocess.run([*signer, "sign", "--ks", key, "--ks-key-alias", "familly-mdm",
                            "--ks-pass", password,
                            "--v4-signing-enabled", "false", "--out", apk, source], check=True)
            name = verify_apk(apk, version, tools, package)
            size = apk.stat().st_size
            if not 0 < size <= 200 * 1024 * 1024:
                raise ValueError("Taille de l’APK non prise en charge.")
            sha = hashlib.sha256()
            with apk.open("rb") as stream:
                for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                    sha.update(chunk)
            digest = sha.hexdigest()
            filename = f"{prefix}-{version}-{digest[:12]}.apk"
            return SignedApk(apk, filename, {
                "packageName": package, "versionCode": version, "versionName": name,
                "sizeBytes": size, "sha256": digest, "certificateSha256": CERTIFICATE,
                "downloadUrl": f"{origin}/{filename}",
            })

        mdm = sign(unsigned, PACKAGE, "familly-mdm")
        parent = sign(parent_unsigned, PARENT_PACKAGE, "familly-parent")
        if mdm.metadata["versionName"] != parent.metadata["versionName"]:
            raise ValueError("Les versions Android doivent correspondre.")
        qr = payload(mdm.path, mdm.metadata["downloadUrl"])
        page = render_page(TEMPLATE, mdm.metadata, parent.metadata)
        output.mkdir()
        # /tmp est un tmpfs pendant la signature, le résultat est copié hors du montage.
        for (apk, filename, metadata), manifest in ((mdm, "version.json"), (parent, "version-parent.json")):
            shutil.copyfile(apk, output / filename)
            (output / apk.name).symlink_to(filename)
            (output / manifest).write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
        (output / "index.html").write_text(page, encoding="utf-8")
        qrcode.make(json.dumps(qr, separators=(",", ":"))).save(output / "provision.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("unsigned", "parent_unsigned", "version_file", "secrets", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    publish(args.unsigned, args.parent_unsigned, int(args.version_file.read_text()), args.secrets, args.output)
