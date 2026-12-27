"""Prépare la page publique et active l’IPA privée lorsqu’elle est disponible."""

import html
import json
import os
import plistlib
import re
import sys
from pathlib import Path
from xml.parsers.expat import ExpatError
from zipfile import BadZipFile, ZipFile
from zlib import error as ZlibError

IOS_PROJECT = "https://github.com/williambastard/familly-mdm/archive/refs/heads/main.zip"
IPA_NAME = "familly-parent.ipa"


def ios_version(ipa: Path) -> str:
    """Contrôle le contenu de l’export. La signature est vérifiée sur le Mac."""
    with ZipFile(ipa) as archive:
        manifests = [name for name in archive.namelist()
                     if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        if len(manifests) != 1 or archive.getinfo(manifests[0]).file_size > 1024**2:
            raise ValueError("Manifeste iOS manquant ou invalide.")
        info = plistlib.loads(archive.read(manifests[0]))
        if (info["CFBundleIdentifier"] != "org.familly.mdm.parent" or
                info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]):
            raise ValueError("Application iPhone inattendue.")
        folder = manifests[0].removesuffix("Info.plist")
        for item in (info["CFBundleExecutable"], "embedded.mobileprovision", "_CodeSignature/CodeResources"):
            if not archive.getinfo(folder + item).file_size:
                raise ValueError("Export iOS incomplet.")
        version = info["CFBundleShortVersionString"]
        if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", version):
            raise ValueError("Version iOS invalide.")
        return version


def render_page(template: Path, android: dict, parent: dict, iphone_version: str = "") -> str:
    if iphone_version:
        url = "/" + IPA_NAME
        label = f"Télécharger l’IPA · v{iphone_version}"
        instructions = ("Sur un Mac, téléchargez l’IPA avec l’identifiant <strong>parent</strong> et le mot "
                        "de passe fourni. Utilisez Apple Configurator pour l’installer sur un iPhone enregistré.")
    else:
        url = IOS_PROJECT
        label = "Télécharger le projet iOS (ZIP)"
        instructions = ("L’IPA signée est indisponible. Sur un <strong>Mac</strong>, compilez le projet "
                        "avec Flutter et Xcode en suivant le "
                        '<a href="https://github.com/williambastard/familly-mdm/blob/main/familly_mdm/'
                        'README.md#utiliser-familly-mdm-sur-iphone">guide d’installation</a>.')
    return (template.read_text(encoding="utf-8")
            .replace("{{IOS_URL}}", url)
            .replace("{{IOS_LABEL}}", html.escape(label))
            .replace("{{IOS_INSTRUCTIONS}}", instructions)
            .replace("{{VERSION_NAME}}", html.escape(android["versionName"]))
            .replace("{{VERSION_CODE}}", str(android["versionCode"]))
            .replace("{{SIZE_MIB}}", f'{android["sizeBytes"] / 1024**2:.1f}'.replace(".", ","))
            .replace("{{PARENT_SIZE_MIB}}", f'{parent["sizeBytes"] / 1024**2:.1f}'.replace(".", ","))
            .replace("{{PARENT_SHA256}}", parent["sha256"])
            .replace("{{SHA256}}", android["sha256"]))


def prepare_site(site: Path, template: Path, ipa: Path, password_hash: str) -> str:
    # Seul le fichier monté explicitement peut être proposé, hors de la racine publique.
    version = ""
    if password_hash or ipa.is_file():
        try:
            if not re.fullmatch(r"\$2[aby]\$(?:0[4-9]|[12][0-9]|3[01])\$[./A-Za-z0-9]{53}", password_hash):
                raise ValueError("Empreinte bcrypt requise.")
            version = ios_version(ipa)
        except (OSError, ValueError, KeyError, TypeError, BadZipFile, RuntimeError,
                ExpatError, ZlibError, plistlib.InvalidFileException):
            print("IPA désactivée. Vérifiez l’export Familly MDM et FAMILLY_IOS_PASSWORD_HASH.", file=sys.stderr)
    android = json.loads((site / "version.json").read_text(encoding="utf-8"))
    parent = json.loads((site / "version-parent.json").read_text(encoding="utf-8"))
    (site / "index.html").write_text(render_page(template, android, parent, version), encoding="utf-8")
    return "private_ipa" if version else "no_ipa"


if __name__ == "__main__":
    print(prepare_site(Path("/srv/release"), Path("/app/index.html"), Path("/srv/ios") / IPA_NAME,
                       os.environ.get("FAMILLY_IOS_PASSWORD_HASH", "")))
