"""Signe la compilation Android isolée et ne publie que les fichiers vérifiés."""

import argparse
import base64
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

from provision import payload

PACKAGE = "org.familly.mdm"
# Identité publique de la première diffusion. Une autre clé casserait les mises à jour.
ROOT = Path(__file__).resolve().parents[1]
CERTIFICATE = (ROOT / "android/mdm-certificate.sha256").read_text(encoding="ascii").strip()
TEMPLATE = ROOT / "deploy/apk/index.html"


def verify_apk(apk: Path, version: int, tools: Path) -> str:
    """Vérifie la signature et le manifeste Android, puis renvoie le nom de version."""
    certs = subprocess.check_output(
        [tools / "apksigner", "-J-enable-native-access=ALL-UNNAMED", "verify", "--print-certs", apk],
        text=True,
    )
    if re.findall(r"certificate SHA-256 digest: ([a-f0-9]+)", certs) != [CERTIFICATE]:
        raise ValueError("Certificat de diffusion inattendu.")
    badging = subprocess.check_output([tools / "aapt2", "dump", "badging", apk], text=True)
    info = re.search(r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", badging, re.M)
    if (not info or info[1] != PACKAGE or int(info[2]) != version or
            "application-debuggable" in badging or not 1 < version <= 2_100_000_000):
        raise ValueError("Paquet, version ou mode de compilation incorrect.")
    return info[3]


def publish(unsigned: Path, version: int, secrets: Path, output: Path) -> None:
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
        apk = Path(tmp) / "signed.apk"
        subprocess.run([tools / "zipalign", "-c", "-P", "16", "4", unsigned], check=True)
        subprocess.run([*signer, "sign", "--ks", key, "--ks-key-alias", "familly-mdm",
                        "--ks-pass", password,
                        "--v4-signing-enabled", "false", "--out", apk, unsigned], check=True)
        name = verify_apk(apk, version, tools)
        size = apk.stat().st_size
        if not 0 < size <= 200 * 1024 * 1024:
            raise ValueError("Taille de l’APK non prise en charge.")
        with apk.open("rb") as stream:
            sha = hashlib.sha256()
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                sha.update(chunk)
        digest = sha.hexdigest()
        filename = f"familly-mdm-{version}-{digest[:12]}.apk"
        metadata = {
            "packageName": PACKAGE, "versionCode": version, "versionName": name,
            "sizeBytes": size, "sha256": digest, "certificateSha256": CERTIFICATE,
            "downloadUrl": f"{origin}/{filename}",
        }
        qr = payload(apk, metadata["downloadUrl"])
        page = (TEMPLATE.read_text(encoding="utf-8")
                .replace("{{VERSION_NAME}}", html.escape(name))
                .replace("{{VERSION_CODE}}", str(version))
                .replace("{{SIZE_MIB}}", f"{size / 1024**2:.1f}".replace(".", ","))
                .replace("{{SHA256}}", digest))
        output.mkdir()
        # /tmp est un tmpfs pendant la signature, le résultat est copié hors du montage.
        shutil.copyfile(apk, output / filename)
        (output / "familly-mdm.apk").symlink_to(filename)
        (output / "version.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
        (output / "index.html").write_text(page, encoding="utf-8")
        qrcode.make(json.dumps(qr, separators=(",", ":"))).save(output / "provision.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("unsigned", "version_file", "secrets", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    publish(args.unsigned, int(args.version_file.read_text()), args.secrets, args.output)
